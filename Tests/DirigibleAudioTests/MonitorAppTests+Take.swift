import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The app meter around a take: the hand-over, the come back, and no monitor wait in a stop or a
/// Retry Finalize (decision 0015).
extension MonitorAppTests {
    /// Sends 0.5 s of records into attach number `attach` of `uid`, from the take start.
    func playTake(_ hal: TestHAL, _ uid: String, attach: Int) -> SyntheticInput {
        let input = SyntheticInput(hal, uid)
        var clock = DeviceClock()
        input.play(clock.run(seconds: 0.5), attach: attach, takeStartIn: url)
        return input
    }

    // MARK: C9, C10

    /// C10: after the stop, the app meter comes back with a tap of its own.
    @Test func theTakeReplacesTheAppMonitorTap() async throws {
        let hal = hal()
        let studio = try await studio(hal)
        try await studio.monitor(armed: ["guest"])
        await until("no monitor tap") { hal.inputs(Self.zoomUID).count == 1 }

        try await studio.startRecording(armed: ["guest"], playhead: 0)
        let input = playTake(hal, Self.zoomUID, attach: 2)
        await input.wait()
        await until("the monitor tap stays") { hal.calls.contains("destroyTap \(Self.zoomUID)") }
        #expect(taps(hal) == 2, "\(hal.calls)")
        #expect(studio.liveTracks["guest"]?.state == .recording)
        try await passTakeTime(studio, seconds: 0.6)
        try await studio.stopRecording()

        #expect(studio.liveTracks["guest"]?.state == .monitoring)
        await until("no tap of the come back") { taps(hal) == 3 }
        let clip = try #require(clips(studio, "guest").first, "a clip on the app track")
        #expect(clips(studio, "guest").count == 1)
        #expect(abs(clip.length.count - 24_000) <= 1, "the take has each record from the first")
        await studio.settle()
    }

    @Test func aMonitorTapAtThePromptDoesNotDelayTheStart() async throws {
        let hal = hal()
        hal.holdAttach(Self.zoomUID)
        defer { hal.releaseAttach(Self.zoomUID) }
        let studio = try await studio(hal)
        studio.environment.startLimit = .seconds(120)
        studio.environment.stopLimit = .seconds(120)
        try await studio.monitor(armed: ["host", "guest"])
        await until("the app attach is not at the prompt") { hal.heldAttachCount(Self.zoomUID) == 1 }

        let watch = Stopwatch()
        try await studio.startRecording(armed: ["host", "guest"], playhead: 0)

        // A wait for the held monitor attach ends only at the start limit (120 s).
        #expect(watch.elapsed < .seconds(60), "the start waits for the monitor app writer (wall \(watch.wall))")
        let input = playTake(hal, "mic", attach: 2)
        await input.wait()
        try await passTakeTime(studio, seconds: 0.6)
        // A wait for the prompt in the stop ends only at the stop limit (120 s).
        let stop = Stopwatch()
        try await studio.stopRecording()
        #expect(stop.elapsed < .seconds(60), "the stop waits for the prompt (wall \(stop.wall))")
        #expect(clips(studio, "host").count == 1)
        await studio.settle()
    }
}
