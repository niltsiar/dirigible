import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The tail of a take that a person stops (decision 0070, **Stop**): the clip keeps the sound up to
/// the stop. `StopTailTests` has the rules of the writer.
@MainActor
struct StopTailStudioTests {
    let folder: TemporaryFolder
    let url: URL
    /// The latency is 300 ms.
    let box = InputDevice(
        uid: "box", name: "Slow Box", nominalRate: 48_000, availableRates: [48_000...48_000],
        channelsPerBuffer: [1], latency: 14_400)!

    /// Track `t1` on `box` and track `t2` on Zoom, both mono.
    init() throws {
        folder = try TemporaryFolder()
        url = try writeShow(
            in: folder, host: .device(uid: "box", channels: .mono(1)),
            guest: (layout: .mono, route: .app(bundleID: AppTakeTests.zoom)))
    }

    /// A studio on `hal`. The limit of the tail is 1 h, longer than each wait of a test. A tail that
    /// does not end makes the stop throw at the hang bound.
    func studio(_ hal: TestHAL) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        studio.environment.tapsAvailable = true
        studio.environment.inputTail = { _ in 3_600_000_000_000 }
        studio.environment.stopLimit = waitBound
        return studio
    }

    /// The phase after the queue ran each call and each event before this one.
    func phase(_ writer: DeviceWriter) -> DeviceWriter.Phase { writer.queue.sync { writer.phase } }

    /// The one clip of `track` has the sound from the take start at `start` to the end of `writer`,
    /// and at most one record of 480 frames more.
    func expectClipToTheStop(
        _ studio: Studio, _ writer: DeviceWriter, track: TrackID = "t1", start: UInt64
    ) throws {
        #expect(clips(studio, track).count == 1)
        let clip = try #require(clips(studio, track).first)
        let take = Double(writer.lifecycle.endHostNanos - start) * 48_000 / 1e9
        let length = Double(clip.length.count)
        #expect(clip.start == 0)
        // A host time in ticks loses less than one frame.
        #expect(length >= take - 1 && length <= take + 481, "the clip has \(length) of the \(take) frames of the take")
    }

    /// `box` delivers each record 400 ms after its host time, so 700 ms of the take are in flight at
    /// the stop.
    @Test func aStopKeepsTheFramesInFlight() async throws {
        let hal = TestHAL([box])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
        let writer = try #require(studio.writers["box"])
        let input = SyntheticInput(hal, "box")
        var clock = DeviceClock(hostNanos: Double(start))
        input.play(clock.run(seconds: waitBound / .seconds(1) + 10), pace: .lagging(nanos: 400_000_000))
        // The bytes of 1 s of 24-bit samples.
        await until("1 s of input did not come") { writer.wavBytes >= 144_000 }

        try await studio.stopRecording()
        await input.wait()

        try expectClipToTheStop(studio, writer, start: start)
        #expect(studio.lastTake?.gaps == [:])
        #expect(hal.tries("box").count == 1)
    }

    /// The app has no latency, and its last 100 ms are in flight at the stop. Its writer keeps them,
    /// finishes, and destroys its aggregate. The destroy posts a device-list event to the writer of
    /// `box`, whose last frames did not come yet.
    @Test func theEndOfAnAppDoesNotEndTheTailOfAMicrophone() async throws {
        let hal = TestHAL([box])
        hal.setApp(AppTakeTests.zoom, AppTakeTests.found(), name: "zoom.us")
        hal.watchers.postAggregateEvents()
        let studio = try await studio(hal)
        let (lookUp, lookUps) = (studio.environment.hal.lookUp, StepCounter())
        studio.environment.hal.lookUp = { uid in
            _ = lookUps.next()
            return lookUp(uid)
        }
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
        let writer = try #require(studio.writers["box"])
        let app = try #require(studio.writers[AppTakeTests.zoomUID])
        let attached = try #require(hal.current("box"))
        let (input, appInput) = (SyntheticInput(hal, "box"), SyntheticInput(hal, AppTakeTests.zoomUID))
        var clock = DeviceClock(hostNanos: Double(start))
        let first = clock.run(seconds: 0.5)
        input.play(first)
        appInput.play(first)
        await input.wait()
        await appInput.wait()
        let attachedApp = try #require(hal.current(AppTakeTests.zoomUID))
        try await passTakeTime(studio, seconds: 0.6)

        // The hold of the app writer puts its finish after the start of the tail.
        let held = Gate()
        defer { held.open() }
        app.queue.async { held.waitOnce() }
        let stop = Task { try await studio.stopRecording() }
        await until("the stop did not reach the writer of box") { phase(writer) != .running }
        #expect(phase(writer) == .ending, "box has no tail")
        let before = lookUps.calls
        held.open()
        // The rest of the frames up to the stop, and 100 ms more.
        let end = Double(writer.lifecycle.endHostNanos - start) / 1e9
        var appClock = clock
        appInput.play(appClock.run(seconds: end + 0.1 - 0.5), into: attachedApp)
        await appInput.wait()
        await until("the app writer did not finish") { app.finishRecord != nil }
        #expect(phase(writer) == .ending, "the end of the app ended the tail")
        #expect(lookUps.calls > before, "no device-list event came in the tail")

        // The rest of the frames up to the stop + the latency, and 100 ms more.
        input.play(clock.run(seconds: end + 0.3 + 0.1 - 0.5), into: attached)
        await input.wait()
        try await stop.value

        try expectClipToTheStop(studio, writer, start: start)
        try expectClipToTheStop(studio, app, track: "t2", start: start)
        #expect(studio.lastTake?.gaps == [:])
        #expect(hal.tries("box").count == 1)
    }

    /// The limit is the latency + 250 ms, and 1 s at most: for a stop in the app, and for the timer
    /// of a timed take. The latencies are 43.2 ms (a built-in microphone), 750 ms, and 60 s.
    @Test(
        arguments: [(2_073, 293_187_500), (36_000, 1_000_000_000), (2_880_000, 1_000_000_000)] as [(Int, UInt64)])
    func theLimitOfTheTailIsOneSecond(latency: Int, limit: UInt64) throws {
        let device = try #require(
            InputDevice(
                uid: "box", name: "Slow Box", nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [1], latency: latency))

        #expect(CaptureEnvironment.live.inputTail(UInt64(device.latencyNanos)) == limit)
        #expect(timedTakeStop(end: takeStart, devices: [usbMic, device]) == takeStart + limit)
    }
}
