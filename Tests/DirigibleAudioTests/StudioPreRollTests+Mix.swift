import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C11 of run record-monitor-fader: a mix change during a pre-roll take reaches the take mix of
/// the Player (decision 0070 **One Player session**).
extension StudioPreRollTests {
    /// T = 2 s and 1 s of pre-roll; M on `t2` (heard, not armed) during the take: from T, where
    /// the take mix cuts `t1`, the Player plays silence in place of `t2`.
    @Test func aMuteDuringAPreRollTakeReachesTheTakeMix() async throws {
        let studio = try await studio()
        try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1)

        try studio.changeMix(.muted(true, tracks: ["t2"]))

        let clock = ContinuousClock()
        let end = clock.now + .seconds(10)
        while await studio.play.player?.session.track("t2")?.isMuted != true, clock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        let played = try #require(await studio.play.player?.session)
        #expect(played.track("t2")?.isMuted == true, "C11: the Player has the mute")
        let isTakeMix = played == takeMix(studio.session, armed: ["t1"], from: 96_000)
        #expect(isTakeMix, "C11: the Player has the take mix")
        let out = await studio.renderOffline(frames: 96_000)
        let fromT = out.flatMap { $0[48_000...] }
        #expect(
            fromT.count == out.count * 48_000 && fromT.allSatisfy { $0 == 0 }, "C11: from T the Player plays silence")
        #expect(studio.transport == .recording(take: 1), "C11: the take goes on: \(studio.transport)")
        try await studio.stopRecording()
    }

    /// C12 c of run release-9-hardening: a fader drag on `t2` (not armed) before a take with a pre-roll.
    /// The take mix plays `t2` at the preview gain. The near input: the armed `t1` is silent from T.
    @Test func aPreviewBeforeAPreRollTakeReachesTheTakeMix() async throws {
        let studio = try await studio()
        let gain = try #require(Gain(dB: -6))
        try studio.previewGain(gain, track: "t2")

        try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1)

        let played = try #require(await studio.play.player?.session)
        #expect(played.track("t2")?.gain == gain, "C12 c: the Player has the preview gain")
        #expect(studio.session.track("t2")?.gain == .zero, "control: the session keeps its gain")
        let out = await studio.renderOffline(frames: 96_000)
        var fromT = package.session
        try fromT.clear(0..<192_000, on: ["t1"])
        try fromT.setGain(gain, track: "t2")
        expectMix(
            out.map { Array($0[48_000...]) }, try package.mix(96_000..<144_000, session: fromT), "C12 c: from T")
        studio.endPreview()
        try await studio.stopRecording()
    }
}
