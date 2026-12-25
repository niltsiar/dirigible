import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C7 c of run track-compressor (decision 0084 D5): a compressor that enters or leaves the stages
/// of an entry is a stage change, so it dips the monitor through the dry input, and the detector
/// starts from zero state. An amount change keeps the detector. The input is the tones of
/// `ListenRingMixMatchTests` on channel 1 of a mono track at 48 kHz, and a ramp lasts 240 frames.
struct ListenRingMixCompressorTests {
    /// Each `expectDip` takes the compressor off or on at push 9 and back at push 17. The reference
    /// of push 9 and the reference of push 17 hear silence before that push, so their detectors are
    /// at zero state there. A bypass reaches the push as no compressor, as an off compressor does.
    @Test func aCompressorChangeDipsThroughDry() throws {
        let full = try ListenPushTests.compressor(100)
        let voice = EQSectionsTests.voice
        let match = try ListenRingMixMatchTests.cascade()
        typealias Stages = ListenRingMixEQTests.Stages
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, compressor: full), to: Stages(eq: voice),
            "C7 c: the compressor off and on under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice), to: Stages(eq: voice, compressor: full),
            "C7 c: the compressor on and off under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(match: match, compressor: full), to: Stages(match: match),
            "C7 c: the compressor off and on under a match")
    }

    /// After 8 pushes at amount 100, amount 99 plays from the next push with no dip and with the
    /// detector state of amount 100: each frame of the next 4 pushes plays within 0.5 dB of a run at
    /// amount 99 from the start. A dip through dry or a detector restart plays the dry level or
    /// more there. After M + G frames, the last 1,024 played frames are that run within 1e-6.
    @Test func anAmountChangeKeepsTheDetector() throws {
        let signal = ListenRingMixMatchTests.signal(ListenRingMixMatchTests.tones)
        let (full, near) = (try ListenPushTests.compressor(100), try ListenPushTests.compressor(99))
        let track = [ListenTrack(id: "t1", channels: .mono(1), gain: 1)]
        var changed = SignalRun(signal)
        var reference = SignalRun(signal)
        var dry = SignalRun(signal)
        defer { for ring in [changed.ring, reference.ring, dry.ring] { ring.deallocate() } }
        changed.ring.setMix(track, compressors: ["t1": full])
        reference.ring.setMix(track, compressors: ["t1": near])
        dry.ring.setMix(track)
        let all = { (blocks: Int) in
            changed.run(blocks)
            reference.run(blocks)
            dry.run(blocks)
        }
        all(8)
        changed.ring.setMix(track, compressors: ["t1": near])
        all(ListenRingMixMatchTests.blocks - 8)
        let first = try #require(ListenRingMixMatchTests.firstPlayed(dry.played.left, signal.channels[0]))
        var worst = 0.0
        for frame in first + 8 * 512..<first + 12 * 512 where abs(reference.played.left[frame]) > 0.02 {
            let ratio = Double(changed.played.left[frame]) / Double(reference.played.left[frame])
            worst = largerError(worst, abs(20 * log10(ratio)))
        }
        let tail = changed.played.left.count - 1024
        let last = zip(changed.played.left[tail...], reference.played.left[tail...]).map { abs($0 - $1) }
            .largestError()!
        let energy = { (frames: ArraySlice<Float>) in frames.reduce(0.0) { $0 + Double($1) * Double($1) } }
        let reduction = 10 * log10(energy(dry.played.left[tail...]) / energy(reference.played.left[tail...]))
        #expect(reduction > 6, "control: amount 99 plays the tones only \(reduction) dB under the dry input")
        #expect(worst <= 0.5, "C7 c: after the amount change, a frame plays \(worst) dB off amount 99")
        #expect(last <= 1e-6, "C7 c: after M + G frames, the changed run plays \(last) off amount 99")
    }
}
