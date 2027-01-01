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

        await untilHolds("C11: the Player has no mute") {
            await studio.play.player?.session.track("t2")?.isMuted == true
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

    /// C14: a take over the range from 2 s to 3 s, with 1 s of pre-roll: `t1` is silent in the range only, so the
    /// speaker hears the old words after it.
    @Test func theOldAudioPlaysAgainAfterTheRange() async throws {
        let studio = try await studio()
        _ = try await studio.startRecording(
            armed: ["t1"], playhead: 96_000, for: .fixed(until: 144_000), preRoll: 1)

        let out = await studio.renderOffline(frames: 144_000)

        expectMix(out.map { Array($0[48_000..<96_000]) }, try mixWithoutT1(96_000..<144_000), "in the range")
        expectMix(out.map { Array($0[96_000...]) }, try package.mix(144_000..<192_000), "after the range")
        try await studio.stopRecording()
    }
}
