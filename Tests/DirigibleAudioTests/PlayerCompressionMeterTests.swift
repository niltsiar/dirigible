import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C13 of run track-compressor (decision 0084 D8): the Player gives the largest reduction e of each
/// compressed heard track over the piece frames of each chunk, when the output plays the chunk.
/// The Player renders offline; one pull is one chunk of 4 800 frames (0.1 s). A 1 kHz sine at
/// -10 dBFS RMS is 26 dB over the threshold of amount 100, so e is 0.75 x 26 = 19.5 dB.
struct PlayerCompressionMeterTests {
    let forward = Shuttle(direction: .forward, rate: .one)

    /// A stereo 1 kHz sine at `dBFS` RMS for `seconds`, after `silence` seconds of zeros.
    static func sine(_ dBFS: Double, seconds: Double, silence: Double = 0) -> [[Float]] {
        tone([(silence, -.infinity), (seconds, dBFS + 20 * log10(2.0.squareRoot()))])
    }

    static func compressed(_ amount: Int, _ session: Session, tracks: Set<TrackID>) throws -> Session {
        MixReaderCompressorTests.with(try MixReaderCompressorTests.compressor(amount), session, tracks: tracks)
    }

    /// An amount change from 100 to 1 crossfades the next chunk. The value of that chunk is the
    /// value of amount 1, from the soft knee: near input, the render of the old session (amount 100)
    /// gives 19.5 dB.
    @Test func theMeterShowsTheNewAmountInACrossfade() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        let url = package.url
        let player = Player(
            package: { url }, output: .offline, session: try Self.compressed(100, package.session, tracks: ["t1"]))
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        _ = await readings(player, chunks: 5)
        // Offline, the node moves only at a pull: a full feed schedules no chunk before the next pull.
        let full = 5 * 4_800 + Player.depth * 4_800
        _ = await untilHolds("the feed is full") { await player.scheduledFrames >= full }
        let start = await player.scheduledFrames
        await player.update(try Self.compressed(1, package.session, tracks: ["t1"]), revision: 1)
        var values: [Frames: Float] = [:]
        for reading in await readings(player, chunks: 6) { values[reading.frame] = reading.compression["t1"] }

        let curve = try TrackCompressor.Amount(1).curve
        let over = -10 - curve.threshold
        let knee = over + curve.knee / 2
        let expected = Float((1 - 1 / curve.ratio) * knee * knee / (2 * curve.knee))
        let old = try #require(values[Frames(start)], "the chunk before the crossfade is heard")
        #expect(abs(old - 19.5) <= 0.05, "control: the chunk before the crossfade gives amount 100: \(old)")
        let crossfaded = try #require(values[Frames(start + 4_800)], "the crossfade chunk is heard")
        #expect(
            abs(crossfaded - expected) <= 0.05,
            "C13: the crossfade chunk gives \(crossfaded) dB, not the \(expected) dB of amount 1")
    }

    /// A play start and a stop clear the Player value of the studio: after a play and a stop, the
    /// next play reads no value until the Player gives one of that play.
    @MainActor @Test func aNewPlayReadsNoValueOfTheLastPlay() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        package.session = try Self.compressed(100, package.session, tracks: ["t1"])
        let studio = try await studioInPlay(package)
        await until("the first play gives 19.5 dB") { abs((studio.compression["t1"] ?? 0) - 19.5) <= 0.05 }
        await studio.perform(.playStop)
        #expect(studio.play.compression.isEmpty, "the stop keeps \(studio.play.compression)")
        await studio.perform(.seek(.start))
        let start = Task { await studio.perform(.playStop) }
        // The play start sets `playback` before its first await; the Player reading comes later.
        var yields = 0
        while studio.playback == .stopped, yields < 1_000 {
            await Task.yield()
            yields += 1
        }
        #expect(studio.playback != .stopped, "the second play starts")
        #expect(studio.compression.isEmpty, "the second play reads \(studio.compression) of the first play")
        await start.value
        _ = await studio.renderOffline(frames: 96_000)
        await until("the second play gives 19.5 dB") { abs((studio.compression["t1"] ?? 0) - 19.5) <= 0.05 }
        await studio.perform(.playStop)
        await studio.settle()
    }
}

/// The studio of `package`, written first, in play from the start, after 2 s of its output.
@MainActor func studioInPlay(_ package: MixPackage) async throws -> Studio {
    try package.session.write(to: package.url)
    let studio = try await Studio.open(package.url)
    studio.environment = .test(TestHAL([]))
    await studio.perform(.seek(.start))
    await studio.perform(.playStop)
    _ = await studio.renderOffline(frames: 96_000)
    return studio
}
