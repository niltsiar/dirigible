import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A stereo session with one clip of the 1 kHz `parts` at timeline 0, and its offline Player.
/// Keep the package: its folder goes with it.
func loudnessPlayer(_ parts: [(seconds: Double, dBFS: Double)]) throws -> (player: Player, package: MixPackage) {
    let package = try MixPackage()
    let signal = tone(parts)
    try package.addFile("f1", channels: signal)
    try package.addTrack(
        "t1", layout: .stereo, clip: "c1", file: "f1", start: 0, offset: 0, length: Frames(signal[0].count))
    let url = package.url
    return (Player(package: { url }, output: .offline, session: package.session), package)
}

/// The reading of an offline `player` after each of `chunks` pulls of one chunk.
func readings(_ player: Player, chunks: Int) async -> [Player.Reading] {
    var readings: [Player.Reading] = []
    for _ in 0..<chunks {
        _ = await player.renderOffline(frames: 4_800)
        readings.append(await player.reading())
    }
    return readings
}

/// Run 9b criteria 9, 10, 11, and 20: the Player meters the heard mix of a 1x forward play.
/// The Player renders offline; one pull is one chunk of 4 800 frames (0.1 s).
struct PlayerLoudnessTests {
    let forward = Shuttle(direction: .forward, rate: .one)

    /// A meter fed at render time reads about -25.9 at 2.8 s: its chunks end up to 0.3 s ahead.
    /// The pulls of the test can keep the feed only 1 chunk ahead. So from 2.5 s to 3.0 s each
    /// reading waits for a refill tick, which schedules 3 chunks ahead, as the device clock does.
    @Test func theValueMatchesTheHeardFrame() async throws {
        let (player, package) = try loudnessPlayer([(3, -40), (5, -20)])
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        for chunk in 1...80 {
            _ = await player.renderOffline(frames: 4_800)
            if (25...30).contains(chunk) {
                let ticks = await player.ticks
                await untilHolds("a refill tick runs at chunk \(chunk)") { await player.ticks > ticks }
            }
            let reading = await player.reading()
            let heard = Double(reading.frame.count) / 48_000
            if heard >= 0.4 - 1e-9 && heard <= 2.9 + 1e-9 {
                expectLUFS(reading.loudness.momentary, -40, "M at \(heard) s")
            } else if heard >= 3.4 - 1e-9 {
                expectLUFS(reading.loudness.momentary, -20, "M at \(heard) s")
            }
        }
        _ = package
    }
}
