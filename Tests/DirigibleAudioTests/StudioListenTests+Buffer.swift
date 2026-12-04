import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The take rule of the IO buffer requests in the Studio (decision 0044, probes P5 and P9): no
/// write from the take start to the take end, and a take start waits until the buffer settles.
/// `duo` is device 1 of the test HAL, and its listen request writes "1 128".
extension StudioListenTests {
    func open(_ url: URL, _ hal: TestHAL, buffers: IOBufferRequests) async throws -> Studio {
        let studio = try await open(url, hal)
        studio.environment.ioBuffers = buffers
        return studio
    }

    /// Listens to `t1` and waits for its request.
    func listenWrites(_ studio: Studio, _ fake: BufferFake) async throws {
        try await studio.listen(to: ["t1"])
        await until("the listen of t1 writes 128") { fake.writes == ["1 128"] }
    }

    // MARK: C14

    @Test func aTakeStartWaitsForTheBufferToSettle() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let gate = AsyncGate()
        defer { gate.open() }
        fake.holdSleeps(in: gate)
        let studio = try await open(url, hal, buffers: fake.registry())
        try await listenWrites(studio, fake)
        fake.at(.milliseconds(100))
        let start = Task { try await studio.startRecording(armed: ["t1"], playhead: 0) }
        await gate.entered()
        #expect(fake.sleeps == [fake.t0 + .seconds(1)], "C14: the start waits until 1 s after the write")
        #expect(!hal.calls.contains("attach duo"), "C14: no take writer attaches while the buffer settles")
        gate.open()
        try await start.value
        #expect(hal.calls.contains("attach duo"), "C14: the take writer attaches after the wait")
        try await studio.stopRecording()
        await studio.settle()
        _ = folder
    }

    @Test func aTakeStartLongAfterAWriteDoesNotWait() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let studio = try await open(url, hal, buffers: fake.registry())
        try await listenWrites(studio, fake)
        fake.at(.milliseconds(1100))
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        #expect(fake.sleeps.isEmpty, "C14: a start 1.1 s after the write does not wait")
        #expect(hal.calls.contains("attach duo"))
        try await studio.stopRecording()
        await studio.settle()
        _ = folder
    }

    // MARK: C5

    /// A listen in a take plays at the current size. After the take, the same listen writes.
    @Test func aListenInATakeWritesNoBuffer() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let studio = try await open(url, hal, buffers: fake.registry())
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try await studio.listen(to: ["t1"])
        _ = try #require(await input(hal, "duo"))
        #expect(fake.writes == [], "C5: a listen in a take writes no size")
        try await studio.stopRecording()
        try await studio.listen(to: [])
        #expect(fake.writes == [], "C5: a hold that never wrote restores nothing")
        try await studio.listen(to: ["t1"])
        _ = try #require(await input(hal, "duo", attach: 2))
        #expect(fake.writes == ["1 128"], "C5 control: the listen after the take writes")
        await studio.settle()
        _ = folder
    }

    /// A pre-roll take start is held after its play fixed H_T and before its save: the transport
    /// is still idle, and a listen writes nothing.
    @Test func aListenDuringATakeStartWritesNothing() async throws {
        let package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 192_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 192_000)
        try package.session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let studio = try await open(package.url, hal, buffers: fake.registry())
        studio.environment.outputTerm = { _ in .success(.builtIn) }
        studio.environment.hostNanos = { StudioPreRollTests.hostNow }
        let held = AsyncGate()
        defer { held.open() }
        studio.environment.beforeTakeSave = { await held.wait() }
        let start = Task { try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1) }
        await held.entered()
        #expect(studio.transport == .idle && studio.isStarting)
        try await studio.listen(to: ["t1"])
        _ = try #require(await input(hal, "duo"))
        #expect(fake.writes == [], "C5: a listen during the take start writes no size")
        held.open()
        try await start.value
        try await studio.stopRecording()
        try await studio.listen(to: [])
        #expect(fake.writes == [], "C5: no write after the take")
        await studio.settle()
    }

    // MARK: C6

    /// A listen off in a take restores only after the finalize, when the transport is idle.
    @Test func aReleaseInATakeRestoresAfterIt() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let registry = fake.registry()
        let studio = try await open(url, hal, buffers: registry)
        let finalize = AsyncGate()
        defer { finalize.open() }
        studio.environment.beforeFinalize = { await finalize.wait() }
        try await listenWrites(studio, fake)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try await studio.listen(to: [])
        registry.queue.sync {}
        #expect(fake.writes == ["1 128"], "C6: the listen off in the take writes nothing")
        let stop = Task { try await studio.stopRecording() }
        await finalize.entered()
        registry.queue.sync {}
        #expect(fake.writes == ["1 128"], "C6: no restore during the finalize")
        finalize.open()
        try await stop.value
        #expect(studio.transport == .idle)
        registry.queue.sync {}
        #expect(fake.writes == ["1 128", "1 512"], "C6: the restore after the take end")
        await studio.settle()
        _ = folder
    }

    /// A stop that leaves an unfinished writer (decision 0030) keeps the restore until Retry
    /// Finalize ends that writer.
    @Test func anUnfinishedWriterHoldsTheRestore() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let registry = fake.registry()
        let studio = try await open(url, hal, buffers: registry)
        studio.environment.stopLimit = .milliseconds(500)
        let gate = Gate()
        defer { gate.open() }
        try await listenWrites(studio, fake)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try await studio.listen(to: [])
        hal.holdNextDetach(in: gate)
        await #expect(throws: StudioError.writerDidNotStop("Duo")) { try await studio.stopRecording() }
        #expect(studio.transport == .idle && !studio.unfinishedWriters.isEmpty)
        registry.queue.sync {}
        #expect(fake.writes == ["1 128"], "C6: no restore while a writer is unfinished")
        gate.open()
        studio.environment.stopLimit = busy
        try await studio.retryFinalize()
        registry.queue.sync {}
        #expect(fake.writes == ["1 128", "1 512"], "C6: the restore after Retry Finalize")
        await studio.settle()
        _ = folder
    }

    /// A Studio that is released with an unfinished writer makes no take end: a later request of
    /// the registry writes nothing.
    @Test func aReleasedStudioWithAnUnfinishedWriterKeepsTheTake() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let registry = fake.registry()
        let gate = Gate()
        defer { gate.open() }
        var studio: Studio? = try await open(url, hal, buffers: registry)
        studio!.environment.stopLimit = .milliseconds(500)
        try await studio!.startRecording(armed: ["t1"], playhead: 0)
        hal.holdNextDetach(in: gate)
        await #expect(throws: StudioError.writerDidNotStop("Duo")) { try await studio!.stopRecording() }
        await studio!.settle()
        weak let released = studio
        studio = nil
        await until("the studio is released") { released == nil }
        #expect(registry.request(9, rate: 48_000) == nil)
        #expect(fake.writes == [], "C6: the take count stays raised after the release")
        _ = folder
    }

    // MARK: C7

    /// A listen on the take device through the take keeps its size: no restore and no new request.
    @Test func aMonitorThroughATakeKeepsItsBuffer() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo, usb])
        let fake = BufferFake()
        let registry = fake.registry()
        let studio = try await open(url, hal, buffers: registry)
        try await listenWrites(studio, fake)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try await studio.stopRecording()
        registry.queue.sync {}
        #expect(fake.writes == ["1 128"], "C7: no write from the take start to the take end")
        try await studio.listen(to: [])
        #expect(fake.writes == ["1 128", "1 512"])
        await studio.settle()
        _ = folder
    }
}
