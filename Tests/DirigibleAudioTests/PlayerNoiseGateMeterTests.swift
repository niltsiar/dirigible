import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C5 meter (decision 0088): the Player gives the largest noise gate cut of each gated heard track
/// over the piece frames of each chunk, when the output plays the chunk, and the studio reads it in
/// play. The Player renders offline; one pull is one chunk of 4,800 frames (0.1 s). The standard
/// noise gate cuts -70 dBFS noise by 19.0 dB or more from 200 ms after a -20 dBFS tone.
struct PlayerNoiseGateMeterTests {
    let forward = Shuttle(direction: .forward, rate: .one)

    /// A stereo 200 Hz tone at -20 dBFS for 1 s, then noise at -70 dBFS for `seconds`.
    static func pause(seconds: Double) -> [[Float]] {
        let samples =
            MixReaderNoiseGateTests.tone(-20, frames: 48_000)
            + MixReaderNoiseGateTests.noise(-70, frames: Int(seconds * 48_000))
        return [samples, samples]
    }

    /// The studio reads the cut and the level of the Player in play, no level after a bypass in the
    /// play, and no value after the stop. The level is the largest 10 ms box of the noise in a chunk,
    /// which is up to about 0.6 dB over its RMS of -70 dBFS.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("p", channels: Self.pause(seconds: 3))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "p", start: 0, offset: 0, length: 192_000)
        package.session = MixReaderNoiseGateTests.with(TrackNoiseGate(.standard), package.session, tracks: ["t1"])
        let studio = try await studioInPlay(package)
        await until("the studio reads 19.0 dB or more of the Player in play") {
            (studio.gateReductions["t1"] ?? 0) >= 19.0
        }
        let level = studio.gateLevels["t1"]
        #expect(level.map { (-72 ... -67).contains($0) } == true, "the level is \(String(describing: level)) dB")

        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setNoiseGate(["t1": TrackNoiseGate(.standard, isBypassed: true)])
        }
        await untilHolds("the Player has the bypass") {
            await studio.play.player?.session.track("t1")?.noiseGate.isBypassed == true
        }
        // The chunks that the feed scheduled before the bypass, its crossfade, and more.
        _ = await studio.renderOffline(frames: 48_000)
        await until("a noise gate bypassed in the play gives no level") { studio.gateLevels["t1"] == nil }
        #expect(studio.playback != .stopped, "the play goes on after the bypass")

        await studio.perform(.playStop)
        #expect(studio.gateReductions.isEmpty && studio.gateLevels.isEmpty, "a stopped studio reads no value")
        await studio.settle()
    }

    /// A stop clears the level of the Player, so the next play does not start with it. The check reads the
    /// Player value, because a stopped studio gives the value of the monitor.
    @MainActor @Test func aStopClearsTheLevelOfThePlayer() async throws {
        let package = try MixPackage()
        try package.addFile("p", channels: Self.pause(seconds: 3))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "p", start: 0, offset: 0, length: 192_000)
        package.session = MixReaderNoiseGateTests.with(TrackNoiseGate(.standard), package.session, tracks: ["t1"])
        let studio = try await studioInPlay(package)
        await until("the studio reads a level of the Player in play") { studio.play.gateLevels["t1"] != nil }

        await studio.perform(.playStop)
        #expect(studio.play.gateLevels.isEmpty, "the level of the play stays after the stop")
        await studio.settle()
    }
}
