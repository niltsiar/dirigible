import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C8 c of run track-gate (decision 0088): a noise gate or a compressor that enters or leaves the
/// detector of an entry, and new lengths of a part, are a stage change: the monitor dips through
/// the dry input, and the detector starts from zero state. A threshold or range change keeps the
/// detector state, and the cut stays in [0, range]. The ring runs at 48 kHz, a mono track plays
/// channel 1, and a ramp lasts 240 frames.
struct ListenRingMixNoiseGateTests {
    typealias Stages = ListenRingMixEQTests.Stages

    /// The amplitudes of the tones of `ListenRingMixMatchTests`, 10 dB lower: they play at about
    /// -24 dBFS, so a noise gate at -20 dBFS cuts them by about 12 dB.
    static let tones = ListenRingMixMatchTests.tones.map { ($0.0 * pow(10, -10.0 / 20), $0.1) }

    static func gate(amount: Int? = nil, rate: Int = 48_000) throws -> CompressorDetector.Parameters {
        try ListenPushTests.noiseGate(-20, 20, amount: amount, rate: rate)
    }

    /// A 1 kHz tone of `decibels` dBFS RMS, from one period of 48 frames, so each 10 ms box holds the same power.
    static func steadyTone(_ frames: Int, decibels: Double = -20) -> [Float] {
        let amplitude = pow(10, decibels / 20) * 2.0.squareRoot()
        let period = (0..<48).map { Float(amplitude * sin(2 * Double.pi * Double($0) / 48)) }
        return (0..<frames).map { period[$0 % 48] }
    }

    /// The run plays `from` for 8 pushes, `to` for 8, then `from` again; neither is dry. Push 8
    /// crossfades from the `from` reference to the dry input over 240 frames (within 1e-4) and plays
    /// dry to its end. From push 9 the run plays a reference that is dry up to push 9 and then takes
    /// `to`, so its sections and its detector start from zero state at push 9, within 1e-6. Pushes 16
    /// and 17 dip back the same way.
    static func expectDip(from: Stages, to: Stages, _ name: String) throws {
        let signal = ListenRingMixMatchTests.signal(Self.tones)
        var runs = (0..<5).map { _ in SignalRun(signal) }
        defer { for run in runs { run.ring.deallocate() } }
        let all = { (blocks: Int) in for index in runs.indices { runs[index].run(blocks) } }
        try from.set(on: runs[0].ring)
        try from.set(on: runs[1].ring)
        for index in 2..<5 { try Stages().set(on: runs[index].ring) }
        all(8)
        try to.set(on: runs[0].ring)
        all(1)
        try to.set(on: runs[3].ring)
        all(7)
        try from.set(on: runs[0].ring)
        all(1)
        try from.set(on: runs[4].ring)
        all(ListenRingMixMatchTests.blocks - 17)
        let (run, old, dry, new, back) = (
            runs[0].played, runs[1].played, runs[2].played, runs[3].played, runs[4].played
        )
        guard let first = ListenRingMixMatchTests.firstPlayed(dry.left, signal.channels[0]) else {
            Issue.record("\(name): the dry reference does not play its input")
            return
        }
        var misses = 0
        for push in 8..<ListenRingMixMatchTests.blocks {
            for k in 0..<512 where first + push * 512 + k < run.left.count {
                let frame = first + push * 512 + k
                let weight = Float(k + 1) / 240
                let (value, bound): (Float, Float) =
                    switch push {
                    case 8 where k < 240: ((1 - weight) * old.left[frame] + weight * dry.left[frame], 1e-4)
                    case 16 where k < 240: ((1 - weight) * new.left[frame] + weight * dry.left[frame], 1e-4)
                    case 8, 16: (dry.left[frame], 1e-6)
                    case 9..<16: (new.left[frame], 1e-6)
                    default: (back.left[frame], 1e-6)
                    }
                if !(abs(run.left[frame] - value) <= bound) { misses += 1 }
            }
        }
        let change = (first + 10 * 512..<first + 16 * 512).map { abs(old.left[$0] - new.left[$0]) }.max() ?? 0
        #expect(change > 1e-3, "control: \(name): the two stage sets play \(change) apart")
        #expect(misses == 0, "\(name): \(misses) frames from push 8 are off the dip through dry")
    }

    /// Off, on, and bypass of a noise gate reach the push as a noise gate part that leaves or enters.
    @Test func aNoiseGateChangeDipsThroughDry() throws {
        let gate = try Self.gate()
        let (voice, match) = (EQSectionsTests.voice, try ListenRingMixMatchTests.cascade())
        try Self.expectDip(
            from: Stages(eq: voice, compressor: gate), to: Stages(eq: voice), "C8 c: the noise gate off and on")
        try Self.expectDip(
            from: Stages(eq: voice), to: Stages(eq: voice, compressor: gate), "C8 c: the noise gate on and off")
        try Self.expectDip(
            from: Stages(match: match, compressor: gate), to: Stages(match: match),
            "C8 c: the noise gate off and on under a match")
    }

    /// With a noise gate on, a compressor that goes on, off, or bypassed is a stage change.
    @Test func aCompressorChangeDipsWithANoiseGateOn() throws {
        let (gate, both) = (try Self.gate(), try Self.gate(amount: 100))
        try Self.expectDip(
            from: Stages(compressor: both), to: Stages(compressor: gate),
            "C8 c: the compressor off and on with a noise gate on")
        try Self.expectDip(
            from: Stages(compressor: gate), to: Stages(compressor: both),
            "C8 c: the compressor on and off with a noise gate on")
    }

    /// A rate change from 48 to 96 kHz gives the push the parts with the lengths of 96 kHz.
    @Test func aRateChangeRestartsTheNoiseGate() throws {
        try Self.expectDip(
            from: Stages(compressor: try Self.gate()), to: Stages(compressor: try Self.gate(rate: 96_000)),
            "C8 c: a rate change on a noise-gate-only track")
        try Self.expectDip(
            from: Stages(compressor: try Self.gate(amount: 100)),
            to: Stages(compressor: try Self.gate(amount: 100, rate: 96_000)),
            "C8 c: a rate change on a noise gate and compressor track")
    }

    /// The played frames of a mono track on channel 1 of `input` with a noise gate at `threshold`
    /// dBFS and `range` dB up to push `change`, then at the new values, and the dry played frames,
    /// with the played frame of input frame 0. A periodic input matches its dry ring at more than one
    /// delay, so the delay comes from a dry ring of noise.
    static func played(
        _ input: [Float], from old: (threshold: Int, range: Int), to new: (threshold: Int, range: Int),
        change: Int
    ) throws -> (run: [Float], dry: [Float], first: Int) {
        let signal = DeviceSignal(channels: [input], layout: [1])
        var (run, dry) = (SignalRun(signal), SignalRun(signal))
        defer { for ring in [run.ring, dry.ring] { ring.deallocate() } }
        let track = [ListenTrack(id: "t1", channels: .mono(1), gain: 1)]
        run.ring.setMix(track, compressors: ["t1": try ListenPushTests.noiseGate(old.threshold, old.range)])
        dry.ring.setMix(track)
        run.run(change)
        dry.run(change)
        run.ring.setMix(track, compressors: ["t1": try ListenPushTests.noiseGate(new.threshold, new.range)])
        run.run(input.count / 512 - change)
        dry.run(input.count / 512 - change)
        let noise = DeviceSignal(channels: [eighthNoise(ListenPushTests.blocks * 512, seed: 9)], layout: [1])
        let first = try #require(ListenPushTests.played(noise)?.first, "the dry ring plays its input")
        return (run.played.left, dry.played.left, first)
    }

    /// After 8 pushes at -25 dBFS, a threshold of -26 dBFS plays with the detector state kept: from 7
    /// frames after the first grid frame of the change, each frame is the frame of a run at -26 dBFS
    /// from the start within 1e-6. On the steady tone at -30 dBFS the cut is 15 dB at -25 dBFS and 12
    /// dB at -26 dBFS. A dip through dry plays the tone at 0 dB, and a detector restart cuts 20 dB
    /// until the box fills.
    @Test func aThresholdChangeKeepsTheDetector() throws {
        let tone = Self.steadyTone(ListenRingMixMatchTests.blocks * 512, decibels: -30)
        let changed = try Self.played(tone, from: (-25, 20), to: (-26, 20), change: 8)
        let reference = try Self.played(tone, from: (-26, 20), to: (-26, 20), change: 8)
        let start = changed.first + 8 * 512
        let before = (start - 512..<start).map { abs(changed.run[$0] - reference.run[$0]) }.max() ?? 0
        let after = (start + 7..<changed.run.count).map { abs(changed.run[$0] - reference.run[$0]) }.largestError() ?? 0
        #expect(before > 1e-3, "control: -25 and -26 dBFS play only \(before) apart")
        #expect(after <= 1e-6, "C8 c: after the threshold change, a frame plays \(after) off -26 dBFS")
    }

    /// A range change keeps the detector state, and the min of the release map keeps each cut in
    /// [0, range]: each gain is at most 1, the gain with no noise gate. In a pause of -70 dBFS noise
    /// and during the -20 dBFS tone, the range drops from 20 to 6 dB and rises from 6 to 20 dB at
    /// push 16. Each gain is at least the gain of the old range before the change, of the larger range
    /// up to 7 frames after the first grid frame of the change, and of the new range from there
    /// (0084 D2: the straight line from the old grid gain). From there a drop in the pause plays the
    /// 6 dB cut within 1e-5, so the push does not dip through dry. Near input: a gate step with no min
    /// of the range plays the tone over the dry input after the drop.
    @Test func aRangeChangeClampsTheCut() throws {
        let frames = ListenRingMixMatchTests.blocks * 512
        let pause = MixReaderNoiseGateTests.noise(-70, frames: frames)
        let change = 16
        for (input, place) in [(pause, "in a pause"), (Self.steadyTone(frames), "during a tone")] {
            for (old, new) in [(20, 6), (6, 20)] {
                let played = try Self.played(input, from: (-55, old), to: (-55, new), change: change)
                let name = "C8 c: a range change from \(old) to \(new) dB \(place)"
                let (line, wide) = (change * 512 + 7, pow(10, -Double(max(old, new)) / 20))
                var (over, under, offCut) = (0, 0, 0.0)
                for frame in 2 * 512..<frames where played.first + frame < played.run.count {
                    let dry = Double(played.dry[played.first + frame])
                    guard dry != 0 else { continue }
                    let gain = Double(played.run[played.first + frame]) / dry
                    let bound =
                        frame < change * 512
                        ? pow(10, -Double(old) / 20) : frame < line ? wide : pow(10, -Double(new) / 20)
                    if !(gain <= 1 + 1e-6) { over += 1 }
                    if !(gain >= bound * (1 - 1e-6)) { under += 1 }
                    if frame >= line && place == "in a pause" && new == 6 {
                        offCut = largerError(offCut, abs(gain - pow(10, -6.0 / 20)))
                    }
                }
                #expect(over == 0, "\(name): \(over) frames play over the gain with no noise gate")
                #expect(under == 0, "\(name): \(under) frames play a cut over the range")
                #expect(offCut <= 1e-5, "\(name): a frame plays \(offCut) off the gain of the 6 dB cut")
            }
        }
    }
}
