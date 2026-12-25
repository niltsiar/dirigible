import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C11 c and g of run track-eq (decision 0083 D5): each change of the mask of an entry dips the
/// monitor through the dry input, and the new sections start from a zero state. The input is the
/// tones of `ListenRingMixMatchTests` on channel 1 of a mono track at 48 kHz, and a ramp lasts
/// 240 frames (5 ms).
struct ListenRingMixEQTests {
    /// The stages of track t1: a match, an EQ, a compressor, and a de-ess, each present or not.
    struct Stages {
        var match: MatchCascade?
        var eq: Spec?
        var compressor: CompressorDetector.Parameters?
        var deess: DeEssDetector.Parameters?

        func set(on ring: ListenRing) throws {
            var cascades: [TrackID: MatchCascade] = [:]
            var eqs: [TrackID: EQSections] = [:]
            if let match { cascades["t1"] = match }
            if let eq { eqs["t1"] = EQSections(try eq.eq(), sampleRate: 48_000) }
            ring.setMix(
                [ListenTrack(id: "t1", channels: .mono(1), gain: 1)], cascades: cascades, eqs: eqs,
                compressors: compressor.map { [TrackID("t1"): $0] } ?? [:],
                deesses: deess.map { [TrackID("t1"): $0] } ?? [:])
        }
    }

    /// The run plays `from` for 8 pushes, `to` for 8 (after a write of `between` with no push
    /// between the two writes), then `from` again. Push 8 goes from the `from` reference to the
    /// dry input over 240 frames and plays dry to its end; push 9 goes from the dry input to the
    /// `to` reference over 240 frames, whose input is 0 before push 9, so its sections start from
    /// a zero state there. Pushes 16 and 17 dip back the same way. No frame steps by more than the
    /// largest step of that reference plus 1e-6.
    static func expectDip(from: Stages, to: Stages, between: Stages? = nil, _ name: String) throws {
        let signal = { (silentBefore: Int) in
            ListenRingMixMatchTests.signal(ListenRingMixMatchTests.tones, silentBefore: silentBefore)
        }
        var run = SignalRun(signal(0))
        var old = SignalRun(signal(0))
        var dry = SignalRun(signal(0))
        var new = SignalRun(signal(9 * 512))
        var back = SignalRun(signal(17 * 512))
        defer { for ring in [run.ring, old.ring, dry.ring, new.ring, back.ring] { ring.deallocate() } }
        try from.set(on: run.ring)
        try from.set(on: old.ring)
        try Stages().set(on: dry.ring)
        try to.set(on: new.ring)
        try from.set(on: back.ring)
        let all = { (blocks: Int) in
            run.run(blocks)
            old.run(blocks)
            dry.run(blocks)
            new.run(blocks)
            back.run(blocks)
        }
        all(8)
        try between?.set(on: run.ring)
        try to.set(on: run.ring)
        all(8)
        try from.set(on: run.ring)
        all(8)
        guard let first = ListenRingMixMatchTests.firstPlayed(dry.played.left, dry.signal.channels[0]) else {
            Issue.record("\(name): the dry reference does not play its input")
            return
        }
        // Each push of the two dips: the reference that it leaves and the one that it reaches.
        let dips: [Int: (leaves: SignalRun, reaches: SignalRun)] = [
            8: (old, dry), 9: (dry, new), 16: (new, dry), 17: (dry, back),
        ]
        var (expected, played, misses) = ([Float](), [Float](), 0)
        for push in 8..<18 {
            for k in 1...512 {
                let frame = first + push * 512 + k - 1
                let weight = Float(min(k, 240)) / 240
                var value = new.played.left[frame]
                if let dip = dips[push] {
                    value = (1 - weight) * dip.leaves.played.left[frame] + weight * dip.reaches.played.left[frame]
                }
                let bound: Float = dips[push] != nil && k < 240 ? 1e-4 : 1e-6
                if !(abs(run.played.left[frame] - value) <= bound) { misses += 1 }
                expected.append(value)
                played.append(run.played.left[frame])
            }
        }
        var change: Float = 0
        for frame in 10 * 512..<16 * 512 {
            let difference: Float = old.played.left[first + frame] - new.played.left[first + frame]
            change = max(change, abs(difference))
        }
        #expect(change > 1e-3, "control: \(name): the two stage sets play \(change) apart")
        #expect(misses == 0, "\(name): \(misses) frames of pushes 8 to 17 are off the dip through dry")
        #expect(
            largestStep(played) <= largestStep(expected) + 1e-6,
            "\(name): a step of \(largestStep(played)) over the dip step \(largestStep(expected))")
    }

    @Test func aSlotThatLeavesTheMaskStartsFromZero() throws {
        let two = Spec(highPass: 80, low: (200, -20, nil))
        try Self.expectDip(
            from: Stages(eq: EQSectionsTests.voice), to: Stages(eq: two), "C11 c: 4 EQ slots to 2 and back")
    }

    @Test func twoWritesBetweenPushesLeaveNoStaleState() throws {
        let two = Spec(highPass: 80, low: (200, -20, nil))
        let otherTwo = Spec(highPass: 100, low: (250, -30, nil))
        try Self.expectDip(
            from: Stages(eq: EQSectionsTests.voice), to: Stages(eq: otherTwo), between: Stages(eq: two),
            "C11 c: two writes, 4 EQ slots to 2 and new values with 2")
    }

    /// A stage that enters or leaves, a band that stops and starts making a section, and the
    /// high-pass off and on are each a mask change.
    @Test func aStageChangeDipsThroughDry() throws {
        let match = try ListenRingMixMatchTests.cascade()
        let voice = EQSectionsTests.voice
        var noMid = voice
        noMid.mid = (3_000, 0, 100)
        var noHighPass = voice
        noHighPass.highPass = nil
        try Self.expectDip(
            from: Stages(match: match, eq: voice), to: Stages(match: match), "C11 g: the EQ off and on under a match")
        try Self.expectDip(
            from: Stages(match: match, eq: voice), to: Stages(eq: voice), "C11 g: a match bypass under the EQ")
        try Self.expectDip(
            from: Stages(eq: voice), to: Stages(eq: noMid), "C11 g: the mid band from +2.0 dB to 0 dB and back")
        try Self.expectDip(
            from: Stages(eq: voice), to: Stages(eq: noHighPass), "C11 g: the high-pass off and on under the bands")
    }
}
