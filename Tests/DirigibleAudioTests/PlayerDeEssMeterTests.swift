import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C5 meter (decision 0086): the Player gives the largest de-ess cut of each de-essed heard track
/// over the piece frames of each chunk, when the output plays the chunk, and the studio reads it in
/// play. The Player renders offline; one pull is one chunk of 4,800 frames (0.1 s). A 10 kHz tone
/// at -20 dBFS with a de-ess at 6,000 Hz and 10 dB gets a cut of 9.0 dB or more.
struct PlayerDeEssMeterTests {
    let forward = Shuttle(direction: .forward, rate: .one)

    /// A stereo 10 kHz tone at -20 dBFS for `seconds`, after `silence` seconds of zeros.
    static func tone(seconds: Double, silence: Double = 0) -> [[Float]] {
        let (zeros, frames) = (Int(silence * 48_000), Int(seconds * 48_000))
        let samples =
            [Float](repeating: 0, count: zeros)
            + (0..<frames).map { Float(0.1 * sin(2 * Double.pi * 10_000 * Double($0) / 48_000)) }
        return [samples, samples]
    }

    /// The studio reads the Player value in play, and no value after the stop.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("tone", channels: Self.tone(seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "tone", start: 0, offset: 0, length: 192_000)
        package.session = MixReaderDeEssTests.with(TrackDeEss(.standard), package.session, tracks: ["t1"])
        let studio = try await studioInPlay(package)
        await until("the studio reads 9.0 dB or more of the Player in play") {
            (studio.deessReductions["t1"] ?? 0) >= 9.0
        }
        await studio.perform(.playStop)
        #expect(studio.deessReductions.isEmpty, "a stopped studio reads no value")
        await studio.settle()
    }
}
