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

    /// `t1` plays the tone and the pause with the standard noise gate. `t2` plays it with the noise
    /// gate but is muted, and `t3` plays it with the noise gate off.
    @Test func eachChunkGivesItsCutWhenTheOutputPlaysIt() async throws {
        let package = try MixPackage()
        try package.addFile("p", channels: Self.pause(seconds: 3))
        for track in ["t1", "t2", "t3"] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID("c" + track), file: "p", start: 0, offset: 0,
                length: 192_000)
        }
        var session = MixReaderNoiseGateTests.with(TrackNoiseGate(.standard), package.session, tracks: ["t1", "t2"])
        try session.setMuted(true, tracks: ["t2"])
        let url = package.url
        let player = Player(package: { url }, output: .offline, session: session)
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        var (tone, pause) = (0, 0)
        for _ in 0..<30 {
            _ = await player.renderOffline(frames: 4_800)
            let reading = await player.reading()
            let (values, heard) = (reading.gate, reading.frame)
            #expect(values["t2"] == nil && values["t3"] == nil, "muted and off give no value at \(heard)")
            let value = try #require(values["t1"], "the gated track has a value at \(heard)")
            if heard >= 9_600 && heard <= 48_000 {
                tone += 1
                #expect(value == 0, "a tone chunk gives 0 when heard at \(heard), not \(value)")
            } else if heard >= 62_400 {
                pause += 1
                #expect(value >= 19.0, "the pause gives \(value) dB at \(heard)")
            }
        }
        #expect(tone > 0 && pause > 0, "\(tone) tone and \(pause) pause readings")
        await player.apply(.stop, number: 2)
        #expect(await player.reading().gate.isEmpty, "a stopped Player gives no value")
    }

    /// The studio reads the Player value in play, and no value after the stop.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("p", channels: Self.pause(seconds: 3))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "p", start: 0, offset: 0, length: 192_000)
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        try studio.edit(ripple: false) { session throws(SessionError) in
            session.tracks[0].noiseGate = TrackNoiseGate(.standard)
        }
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 96_000)
        await until("the studio reads 19.0 dB or more of the Player in play") {
            (studio.gateReductions["t1"] ?? 0) >= 19.0
        }
        await studio.perform(.playStop)
        #expect(studio.gateReductions.isEmpty, "a stopped studio reads no value")
        await studio.settle()
    }
}
