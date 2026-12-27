import DirigibleCore
import Foundation
import Observation
import Testing
import os

@testable import DirigibleAudio

/// Run 9b criterion 12: `Studio.loudness` holds the values of the heard frame. It has M and S
/// only while a 1x forward play runs; every stop holds I and TP. No view observes it.
@MainActor
struct StudioLoudnessTests {
    let package: MixPackage
    let mic = InputDevice(
        uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
        latency: 0)!

    /// Track `t1` (stereo, on `mic` channels 1 and 2) with 5 s at -30 dBFS, then 5 s at -20 dBFS.
    init() throws {
        package = try MixPackage()
        let signal = tone([(5, -30), (5, -20)])
        try package.addFile("f1", channels: signal)
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "f1", start: 0, offset: 0, length: 480_000)
        try package.session.setRoute(Route.device(uid: "mic", channels: .stereo(1, 2)), track: "t1")
        try package.session.write(to: package.url)
    }

    func studio() async throws -> Studio {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([mic]))
        return studio
    }

    func expectHeld(_ studio: Studio, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let values = studio.loudness
        #expect(
            values.momentary == nil && values.shortTerm == nil && values.integrated != nil,
            "\(label): \(values)", sourceLocation: sourceLocation)
    }

    /// A meter fed at render time reads about -29.0 at the stop: 3 unheard blocks at -20 dBFS.
    @Test func stopHoldsIntegratedAndNothingObserves() async throws {
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = studio.loudness
            _ = studio.session
        } onChange: {
            changed.withLock { $0 = true }
        }
        _ = await studio.renderOffline(frames: 96_000)
        await until("the poll did not write the loudness") { studio.loudness.seconds >= 1.9 }
        #expect(studio.loudness.momentary != nil, "M during the play")
        #expect(!changed.withLock { $0 }, "an observer saw a change during the play")

        _ = await studio.renderOffline(frames: 144_000)
        await studio.perform(.playStop)
        expectHeld(studio, "the stop")
        expectLUFS(studio.loudness.integrated, -30, "I at the stop at 5.0 s")
    }
}

/// Decision 0049, C12: `Studio.measureLoudness` stops at a cancel of its caller, at a take start,
/// and at the close of the window.
@MainActor
struct StudioMeasureLoudnessTests {
    /// Track `t1` (stereo) with the clips `c1` and `c2` of 1 s, one block each. The steps of a
    /// measure: 1 before the first progress, 2 the block of `c1`, 3 the block of `c2`.
    static func twoClips() throws -> MixPackage {
        let package = try MixPackage()
        let signal = tone([(1, -20)])
        try package.addFile("f1", channels: signal)
        try package.addFile("f2", channels: signal)
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "f1", start: 0, offset: 0, length: 48_000)
        try package.session.place(Clip(id: "c2", file: "f2", start: 48_000, offset: 0, length: 48_000), on: "t1")
        try package.session.setRoute(Route.device(uid: "duo", channels: .stereo(1, 2)), track: "t1")
        try package.session.write(to: package.url)
        return package
    }

    /// A measure of each clip of `studio`. The value is its error, or nil after a success.
    static func measure(_ studio: Studio) -> Task<StudioError?, Never> {
        let clips = studio.session.tracks.flatMap(\.clips)
        return Task { () async -> StudioError? in
            do throws(StudioError) {
                _ = try await studio.measureLoudness(clips)
                return nil
            } catch {
                return error
            }
        }
    }

    /// The cancel comes while step 3 waits.
    @Test func aCancelOfTheCallerEndsTheLoudness() async throws {
        let package = try Self.twoClips()
        let studio = try await Studio.open(package.url)
        let (gate, steps) = (Gate(), OSAllocatedUnfairLock(initialState: 0))
        defer { gate.open() }
        studio.environment.loudnessBlock = {
            let step = steps.withLock { count in
                count += 1
                return count
            }
            if step == 3 { gate.waitOnce() }
        }
        let clips = studio.session.tracks.flatMap(\.clips)

        let measure = Task { try await studio.measureLoudness(clips) }
        await gate.entered()
        measure.cancel()
        gate.open()
        let result = await measure.result

        switch result {
        case .success: Issue.record("a cancel of the caller did not end the measure")
        case .failure(let error): #expect(error as? StudioError == .loudnessRead(ECANCELED), "\(error)")
        }
        await studio.settle()
    }

    /// The close of the window ends a held measure and waits for it, so the package opens again
    /// after `settle()`.
    @Test func theCloseOfTheWindowEndsTheMeasure() async throws {
        let package = try Self.twoClips()
        var studio: Studio? = try await Studio.open(package.url)
        let gate = Gate(at: 2)
        defer { gate.open() }
        studio?.environment.loudnessBlock = { gate.waitOnce() }
        let measure = Self.measure(try #require(studio))
        await gate.entered()

        let settle = Task { [studio] in await studio?.settle() }
        await until("settle() does not start") { studio?.settling == true }
        gate.open()
        await settle.value

        #expect(await measure.value == .readClosed)
        studio = nil
        // The job thread can hold the lock for an instant after it gave its result.
        await untilHolds("the package does not open again") { (try? await Studio.open(package.url)) != nil }
    }

    /// The end that a take start runs ends a held measure.
    @Test func aTakeStartEndsTheMeasure() async throws {
        let package = try Self.twoClips()
        let studio = try await Studio.open(package.url)
        let gate = Gate(at: 2)
        defer { gate.open() }
        studio.environment.loudnessBlock = { gate.waitOnce() }
        let measure = Self.measure(studio)
        await gate.entered()

        let end = try #require(studio.exportEnd(), "a take start does not end the measure")
        await end()
        gate.open()

        #expect(await measure.value == .readYielded)
        await studio.settle()
    }

    /// Capture comes first: a measure during a take reads no block, and the take goes on.
    @Test func aMeasureDuringATakeIsBusy() async throws {
        let package = try Self.twoClips()
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([duoInput]))
        let blocks = OSAllocatedUnfairLock(initialState: 0)
        studio.environment.loudnessBlock = { blocks.withLock { $0 += 1 } }
        try await studio.startRecording(armed: ["t1"])

        let error = await Self.measure(studio).value

        #expect(error == .busy)
        let count = blocks.withLock { $0 }
        #expect(count == 0, "the measure read \(count) blocks")
        #expect(studio.transport == .recording(take: 1))
        try await studio.stopRecording()
        await studio.settle()
    }

    /// Control: a removed package folder gives the error of a missing file, not a package error.
    @Test func aRemovedPackageGivesTheReadError() async throws {
        let package = try Self.twoClips()
        let studio = try await Studio.open(package.url)
        try FileManager.default.removeItem(at: package.url)

        #expect(await Self.measure(studio).value == .loudnessRead(ENOENT))
        await studio.settle()
    }

    /// C7: the measure is an export read (`EXPORT miss` of C18), so an archived studio refuses it
    /// and keeps each file; after the unarchive it measures.
    @Test func anArchivedStudioRefusesTheMeasure() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        _ = try await studio.archive { _ in }
        let files = try fixture.contents()
        let clips = studio.session.tracks.flatMap(\.clips)

        await #expect(throws: StudioError.archived) { try await studio.measureLoudness(clips) }
        #expect(try fixture.contents() == files, "a refused measure changed a file")

        _ = try await studio.unarchive { _ in }
        let measured = try await studio.measureLoudness(clips)
        #expect(measured.count == 2 && measured.allSatisfy { $0.fault == nil }, "\(measured)")
        await studio.settle()
    }
}
