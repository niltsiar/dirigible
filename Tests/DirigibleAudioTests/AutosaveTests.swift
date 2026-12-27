import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The write chain of decision 0014 (record-ui criteria 1, 2, 3, 19, and 20): each edit saves
/// off the main actor, and no write lands after a later one.
@MainActor
struct AutosaveTests {
    let folder: TemporaryFolder
    let url: URL
    var sessionXML: URL { url.appending(path: "session.xml") }
    let mic = usbMic

    /// Track `t1` on channel 1 of `mic`.
    init() throws {
        folder = try TemporaryFolder()
        url = try writeShow(in: folder)
    }

    func studio(
        _ hal: TestHAL = TestHAL([]),
        save: @escaping @Sendable (Session, PackageLock) async throws(SessionFileError) -> URL = CaptureEnvironment.live
            .saveSession
    ) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, saveSession: save)
        return studio
    }

    func rename(_ studio: Studio, to name: String) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: name) }
    }

    // MARK: Criterion 2

    @Test func anOldAutosaveNeverLandsAfterTheRecordingSave() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let studio = try await studio(TestHAL([mic])) { session, lock throws(SessionFileError) in
            await gate.wait()
            return try session.write(under: lock)
        }
        try rename(studio, to: "Guest")
        await gate.entered()

        async let start: Void = studio.startRecording(armed: ["t1"], playhead: 0)
        await until("the start waits for the chain") { studio.isStarting }
        gate.open()
        try await start

        let saved = try Session(contentsOf: url)
        #expect(saved.recording != nil)
        #expect(saved.track("t1")?.name == "Guest")
        await studio.settle()
    }

    // MARK: Criterion 1

    @Test func eachEditUndoAndRedoIsSaved() async throws {
        let studio = try await studio()

        try rename(studio, to: "Guest")
        await studio.settle()
        #expect(try Session(contentsOf: url) == studio.session)
        #expect(studio.session.track("t1")?.name == "Guest")

        try studio.undo()
        await studio.settle()
        #expect(try Session(contentsOf: url).track("t1")?.name == "Host")

        try studio.redo()
        await studio.settle()
        #expect(try Session(contentsOf: url).track("t1")?.name == "Guest")
    }

    // MARK: Criterion 19

    @Test func settleStopsATakeAndWaitsForItsFinalize() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())))
        input.play(clock.run(seconds: 1))
        await input.wait()

        await studio.settle()

        #expect(studio.transport == .idle)
        #expect(studio.session.track("t1")?.clips.count == 1)
        #expect(try Session(contentsOf: url).recording == nil)
        #expect(try Session(contentsOf: url) == studio.session)
    }

    @Test func settleWaitsForAFinalizeInProgress() async throws {
        let studio = try await studio(TestHAL([mic]))
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let stop = Task { try await studio.stopRecording() }
        // Bounded, so a regression fails the test instead of a hang.
        for _ in 0..<10_000 where studio.transport != .finalizing(take: 1) { await Task.yield() }
        try #require(studio.transport == .finalizing(take: 1))

        await studio.settle()

        #expect(studio.transport == .idle)
        #expect(try Session(contentsOf: url).recording == nil)
        try await stop.value
    }

    @Test func settleWritesAFailedAutosaveOnceMore() async throws {
        let calls = StepCounter { $0 == 1 }
        let studio = try await studio { session, lock throws(SessionFileError) in
            if calls.next() { throw .writeFailed(step: "test", errno: EIO) }
            return try session.write(under: lock)
        }

        try rename(studio, to: "Guest")
        await studio.settle()

        #expect(try Session(contentsOf: url).track("t1")?.name == "Guest")
        #expect(studio.saveError == nil)
        #expect(calls.calls == 2)
    }
}
