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

    /// The studio reads the Player value in play, and no value after the stop.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("p", channels: Self.pause(seconds: 3))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "p", start: 0, offset: 0, length: 192_000)
        package.session = MixReaderNoiseGateTests.with(TrackNoiseGate(.standard), package.session, tracks: ["t1"])
        let studio = try await studioInPlay(package)
        await until("the studio reads 19.0 dB or more of the Player in play") {
            (studio.gateReductions["t1"] ?? 0) >= 19.0
        }
        await studio.perform(.playStop)
        #expect(studio.gateReductions.isEmpty, "a stopped studio reads no value")
        await studio.settle()
    }
}
