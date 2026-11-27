import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// `Studio.record(armed:playhead:for:)`, the call of `dirigible record` (criteria 16 and 23).
@MainActor
struct RecordTests {
    let folder: TemporaryFolder
    let url: URL
    let mic = InputDevice(
        uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!
    let box = InputDevice(
        uid: "box", name: "Box", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!

    /// Track `t1` on `mic` and track `t2` on `box`, both mono.
    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.setRoute(Route.device(uid: "box", channels: .mono(1)), track: "t2")
        try session.write(to: url)
    }

    func studio(_ hal: TestHAL, silenceLimit: Duration = noWatchdog) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, silenceLimit: silenceLimit)
        return studio
    }

    func clipIDs(_ studio: Studio, _ track: TrackID) -> [ClipID] {
        studio.session.track(track).map { $0.clips.map(\.id) } ?? []
    }

    // MARK: Criterion 16

    /// Decision 0048: a stop that comes before the timed start returns leaves no timer, so the
    /// timer never stops a later take.
    @Test func stopDuringTheTimedStartSetsNoTimer() async throws {
        let studio = try await studio(TestHAL([mic]))
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.afterStart = { await gate.wait() }
        studio.environment.takeStop = { _, _ in }
        let start = Task { try await studio.startRecording(armed: ["t1"], playhead: 0, for: .seconds(1)) }
        await gate.entered()
        let stop = Task { try await studio.stopRecording() }
        await until("the stop begins") { studio.transport == .finalizing(take: 1) }

        gate.open()
        #expect(try await start.value == 1)
        try await stop.value

        #expect(studio.takeTimer == nil, "a timer of a take that ended")
        #expect(studio.transport == .idle)
    }

    /// 3 s of records from 0.5 s before the take start: the finalize cuts the frames before the
    /// take start, and the writer the frames after its end, so the stop time does not matter.
    /// Control: 0.5 s.
    @Test(arguments: [1.0, 0.5])
    func aTimedRecordStopsAfterItsDuration(seconds: Double) async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(takeStart) - 500_000_000)
        input.play(clock.run(seconds: 3), takeStartIn: url)

        let result = try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(seconds))
        await input.wait()

        #expect(result == TakeResult(take: 1, end: .requested, gaps: [:]))
        #expect(studio.lastTake == result)
        #expect(studio.transport == .idle)
        #expect(clipIDs(studio, "t1") == ["take1-1-1"])
        let length = try #require(studio.session.track("t1")?.clips.first?.length.count)
        #expect(abs(length - Int(seconds * 48_000)) <= 480, "length \(length)")
        #expect(studio.session.track("t1")?.clips.first?.start == 0)
    }

    /// Decision 0071: `record` returns after the raw sweep job of its take, so `dirigible record`
    /// ends with the CAF of a segment that passes the gate gone. Slow: under load its gate wait
    /// misses its limit (backlog item 1970).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aRecordReturnsAfterTheRawSweepOfItsTake() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        await studio.rawSweep
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.beforeRawStep = { if $0 == .first { await gate.wait() } }
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(takeStart) - 500_000_000)
        input.play(clock.run(seconds: 3), takeStartIn: url)
        let done = StepCounter()
        let record = Task {
            _ = try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(1))
            _ = done.next()
        }
        await gate.entered()
        try await Task.sleep(for: .milliseconds(200))
        #expect(done.calls == 0, "the record waits for the job of its take")
        let segment = SegmentName(stem: "take1-1-1")!
        #expect(rawCaptures(of: studio.session, in: url)[segment] == .removable)

        gate.open()
        await until("the record does not return") { done.calls == 1 }
        try await record.value
        await input.wait()

        let caf = url.appending(path: "Capture/\(segment.cafName)")
        #expect(!FileManager.default.fileExists(atPath: caf.path), "the CAF is gone when the record returns")
    }

    /// A take that ends early returns soon after its end, not after the full duration: a disk
    /// low stop, and a stop from another caller. The limit is 10 s less than the duration. The
    /// `Stopwatch` leaves out the main-actor holds of other suites (run flakes-2, S4).
    @Test(arguments: [TakeEnd.diskLow, .requested])
    func aTimedTakeThatEndsEarlyReturnsSoon(end: TakeEnd) async throws {
        let free = FreeBytes()
        let hal = TestHAL([mic])
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, free: free)
        let stopper = Task { @MainActor in
            await until("the take did not start") { studio.transport == .recording(take: 1) }
            if end == .diskLow { free.value = 0 } else { try? await studio.stopRecording() }
        }
        let watch = Stopwatch()

        let result = try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(60))
        await stopper.value

        #expect(watch.elapsed < .seconds(50), "returned after \(watch.elapsed) (wall \(watch.wall))")
        #expect(result.end == end)
        #expect(studio.transport == .idle)
    }

    /// The take start has a budget of 2 s on an idle Mac (alone: 0.36 s). `until` leaves held
    /// sleeps out of its limit, so this slow test is the check that fails on a slow start.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aTakeStartsWithinItsBudget() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        let start = ContinuousClock.now
        let recorder = Task { @MainActor in
            try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(60))
        }
        await until("the take did not start") { studio.transport == .recording(take: 1) }
        let elapsed = ContinuousClock.now - start
        recorder.cancel()
        _ = try await recorder.value

        #expect(elapsed < .seconds(2), "the take started after \(elapsed)")
    }

    /// A cancelled call stops its take at once, as an early end, and returns its result. Before
    /// the fix, the wait spun on the main actor until the deadline. The limit is 10 s less than
    /// the shorter duration, on a `Stopwatch` that leaves out the main-actor holds of other suites
    /// (run flakes-2, S4). A duration
    /// of 1e12 s trapped in the end time after the save of `<recording>`.
    @Test(arguments: [60, 1e12])
    func aCancelledRecordStopsItsTake(seconds: Double) async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        let recorder = Task { @MainActor in
            try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(seconds))
        }
        await until("the take did not start") { studio.transport == .recording(take: 1) }
        let watch = Stopwatch()

        recorder.cancel()
        let result = try await recorder.value

        #expect(watch.elapsed < .seconds(50), "returned after \(watch.elapsed) (wall \(watch.wall))")
        #expect(result == TakeResult(take: 1, end: .requested, gaps: [:]))
        #expect(studio.transport == .idle)
        #expect(studio.pendingTake == nil)
    }

    /// Another caller stops the take, then starts and stops a new one, before the call wakes.
    /// The call throws `.busy`; before the fix, it returned the result of the other take. A stop
    /// sets `.finalizing` before it suspends, so the call never sees the new take record. Take 1
    /// leaves its anchor, so the new take is take 2 (decision 0024 P10).
    @Test func aNewTakeOfAnotherCallerMakesTheCallBusy() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        let other = Task { @MainActor in
            await until("the take did not start") { studio.transport == .recording(take: 1) }
            try await studio.stopRecording()
            _ = try await studio.startTake(armed: ["t1"], devices: [mic], playhead: 0, hostTimeNanos: 1_000)
            try await studio.stopRecording()
        }

        await #expect(throws: StudioError.busy) {
            try await studio.record(armed: ["t1"], playhead: 0, for: .seconds(60))
        }
        try await other.value

        #expect(studio.lastTake?.take == 2)
        #expect(studio.transport == .idle)
    }

    // MARK: Criterion 23: the take result

    /// The attach of each device in `failing` always throws. Control: none fails, no gap.
    @Test(arguments: [[], ["box"], ["mic", "box"]] as [Set<String>])
    func aDeviceThatDoesNotAttachIsAGap(failing: Set<String>) async throws {
        let hal = TestHAL([mic, box])
        hal.failAttach { uid, _ in failing.contains(uid) ? .status(kAudioHardwareBadDeviceError) : nil }
        let studio = try await studio(hal)
        let micInput = SyntheticInput(hal, "mic")
        let boxInput = SyntheticInput(hal, "box")
        var micClock = DeviceClock(hostNanos: Double(takeStart) + 100_000_000)
        var boxClock = micClock
        if !failing.contains("mic") { micInput.play(micClock.run(seconds: 0.5), takeStartIn: url) }
        if !failing.contains("box") { boxInput.play(boxClock.run(seconds: 0.5), takeStartIn: url) }

        let result = try await studio.record(armed: ["t1", "t2"], playhead: 0, for: .seconds(1))
        await micInput.wait()
        await boxInput.wait()

        let gaps = Dictionary(
            uniqueKeysWithValues: failing.map { (TrackID($0 == "mic" ? "t1" : "t2"), TakeResult.Gap.deviceLost) })
        #expect(result == TakeResult(take: 1, end: .requested, gaps: gaps))
        #expect(clipIDs(studio, "t1") == (failing.contains("mic") ? [] : ["take1-1-1"]))
        #expect(clipIDs(studio, "t2") == (failing.contains("box") ? [] : ["take1-2-1"]))
    }

    /// Records without valid times never restart the watchdog, so the device is lost and the
    /// track has no clip: exit 5 in the CLI. Control: valid times give no gap. The control has a
    /// silence limit of 10 s and records 12 s, so a watchdog that does not restart its clock at
    /// each valid record loses the device. The producer sends until the detach of the stop, for up
    /// to the hang bound, and the invalid case stops only after the loss, so neither a late stop
    /// nor a late attach changes the result.
    @Test(arguments: [false, true])
    func recordsWithoutValidTimesAreAGapWithNoClip(invalid: Bool) async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal, silenceLimit: invalid ? .milliseconds(300) : .seconds(10))
        if invalid {
            let timed = studio.environment.takeStop
            studio.environment.takeStop = { @MainActor stop, clock in
                await timed(stop, clock)
                await until("the device with no valid times is not lost") {
                    hal.inputs("mic").first.map(hal.isDetached) == true
                }
            }
        }
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(takeStart) + 100_000_000)
        input.play(
            clock.run(seconds: 12 + waitBound / .seconds(1)), pace: .realTime, flags: invalid ? [] : validTimes,
            takeStartIn: url)

        let result = try await studio.record(armed: ["t1"], playhead: 0, for: invalid ? .seconds(1) : .seconds(12))
        await input.wait()

        #expect(result.gaps == (invalid ? ["t1": .deviceLost] : [:]))
        #expect(clipIDs(studio, "t1") == (invalid ? [] : ["take1-1-1"]))
        #expect(studio.clipIDs(ofTake: 1) == (invalid ? [] : ["take1-1-1"]))
    }
}
