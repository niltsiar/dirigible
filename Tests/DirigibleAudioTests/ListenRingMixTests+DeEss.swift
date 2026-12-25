import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C8 c of run live-deess (decision 0086 D6): a de-ess that enters or leaves the stages of an
/// entry, and a corner change, are a stage change, so they dip the monitor through the dry input,
/// and the detector starts from zero state. A cut change keeps the detector. The input is the tones
/// of `ListenRingMixMatchTests` on channel 1 of a mono track at 48 kHz: the 3,150 Hz and 5 kHz
/// tones are over the 2,000 Hz corner. A ramp lasts 240 frames.
struct ListenRingMixDeEssTests {
    /// Each `expectDip` takes the de-ess off or on at push 9 and back at push 17. The reference of
    /// push 9 and the reference of push 17 hear silence before that push, so their detectors are at
    /// zero state there. A bypass reaches the push as no de-ess, as an off de-ess does.
    @Test func aDeEssChangeDipsThroughDry() throws {
        let (low, high) = (try ListenPushTests.deess(2_000, 40), try ListenPushTests.deess(6_000, 40))
        let full = try ListenPushTests.compressor(100)
        let voice = EQSectionsTests.voice
        let match = try ListenRingMixMatchTests.cascade()
        typealias Stages = ListenRingMixEQTests.Stages
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, deess: low), to: Stages(eq: voice), "C8 c: the de-ess off and on under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice), to: Stages(eq: voice, deess: low), "C8 c: the de-ess on and off under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(match: match, deess: low), to: Stages(match: match),
            "C8 c: the de-ess off and on under a match")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, deess: high), to: Stages(eq: voice, deess: low),
            "C8 c: the corner from 6,000 to 2,000 Hz and back")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, compressor: full, deess: low), to: Stages(eq: voice, compressor: full),
            "C8 c: the de-ess off and on beside a compressor")
    }

    /// After 8 pushes at 40 dB, 39 dB plays from the next push with no dip and with the detector
    /// state of 40 dB. The split and the boxes do not depend on the cut, and the release of 40 dB
    /// falls under the static cut of 39 dB at the first grid frame, so the gain of each grid frame
    /// after it is the gain of a run at 39 dB from the start. Each frame of the next 4 pushes with a
    /// magnitude over 0.1 plays within 0.5 dB of that run, and from the push after the change each
    /// frame is that run within 1e-6. A dip through dry plays the tones over 3,150 Hz at the dry
    /// level there, and a detector restart plays the start of the split from zero state.
    @Test func aCutChangeKeepsTheDetector() throws {
        let signal = ListenRingMixMatchTests.signal(ListenRingMixMatchTests.tones)
        let (full, near) = (try ListenPushTests.deess(2_000, 40), try ListenPushTests.deess(2_000, 39))
        let track = [ListenTrack(id: "t1", channels: .mono(1), gain: 1)]
        var changed = SignalRun(signal)
        var reference = SignalRun(signal)
        var dry = SignalRun(signal)
        defer { for ring in [changed.ring, reference.ring, dry.ring] { ring.deallocate() } }
        changed.ring.setMix(track, deesses: ["t1": full])
        reference.ring.setMix(track, deesses: ["t1": near])
        dry.ring.setMix(track)
        let all = { (blocks: Int) in
            changed.run(blocks)
            reference.run(blocks)
            dry.run(blocks)
        }
        all(8)
        changed.ring.setMix(track, deesses: ["t1": near])
        all(ListenRingMixMatchTests.blocks - 8)
        let first = try #require(ListenRingMixMatchTests.firstPlayed(dry.played.left, signal.channels[0]))
        var worst = 0.0
        for frame in first + 8 * 512..<first + 12 * 512 where abs(reference.played.left[frame]) > 0.1 {
            let ratio = Double(changed.played.left[frame]) / Double(reference.played.left[frame])
            worst = largerError(worst, abs(20 * log10(ratio)))
        }
        let after = first + 9 * 512..<changed.played.left.count
        let kept = after.map { abs(changed.played.left[$0] - reference.played.left[$0]) }.largestError() ?? .infinity
        let moved = after.map { abs(reference.played.left[$0] - dry.played.left[$0]) }.max() ?? 0
        #expect(moved > 0.01, "control: the de-ess at 39 dB moves the tones by only \(moved)")
        #expect(worst <= 0.5, "C8 c: after the cut change, a frame plays \(worst) dB off 39 dB")
        #expect(kept <= 1e-6, "C8 c: from the push after the cut change, the run plays \(kept) off 39 dB")
    }
}
