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

    /// `t1` plays the tone after 1 s of silence with the standard de-ess. `t2` plays it with the
    /// de-ess but is muted, and `t3` plays it with the de-ess off.
    @Test func eachChunkGivesItsCutWhenTheOutputPlaysIt() async throws {
        let package = try MixPackage()
        try package.addFile("tone", channels: Self.tone(seconds: 3, silence: 1))
        for track in ["t1", "t2", "t3"] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID("c" + track), file: "tone", start: 0, offset: 0,
                length: 192_000)
        }
        var session = MixReaderDeEssTests.with(TrackDeEss(.standard), package.session, tracks: ["t1", "t2"])
        try session.setMuted(true, tracks: ["t2"])
        let url = package.url
        let player = Player(package: { url }, output: .offline, session: session)
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        for _ in 0..<30 {
            _ = await player.renderOffline(frames: 4_800)
            let reading = await player.reading()
            let (values, heard) = (reading.deess, reading.frame)
            #expect(values["t2"] == nil && values["t3"] == nil, "muted and off give no value at \(heard)")
            let value = try #require(values["t1"], "the de-essed track has a value at \(heard)")
            if heard <= 48_000 {
                #expect(value == 0, "the chunk before the tone gives 0 when heard at \(heard), not \(value)")
            } else if heard >= 52_800 {
                #expect(value >= 9.0, "the tone gives \(value) dB at \(heard)")
            }
        }
        await player.apply(.stop, number: 2)
        #expect(await player.reading().deess.isEmpty, "a stopped Player gives no value")
    }

    /// The studio reads the Player value in play, and no value after the stop.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("tone", channels: Self.tone(seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "tone", start: 0, offset: 0, length: 192_000)
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        try studio.edit(ripple: false) { session throws(SessionError) in
            session.tracks[0].deess = TrackDeEss(.standard)
        }
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 96_000)
        await until("the studio reads 9.0 dB or more of the Player in play") {
            (studio.deessReductions["t1"] ?? 0) >= 9.0
        }
        await studio.perform(.playStop)
        #expect(studio.deessReductions.isEmpty, "a stopped studio reads no value")
        await studio.settle()
    }
}
