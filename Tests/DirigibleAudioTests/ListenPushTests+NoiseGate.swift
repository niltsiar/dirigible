import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 b and f of run track-gate (decision 0088): the record monitor plays the noise gate of the
/// track stage, and the push gives its largest cut. The ring runs at 48 kHz, and each track fades
/// in over 240 frames.
extension ListenPushTests {
    /// Detector parameters with a noise gate at `threshold` dBFS and `range` dB, and a compressor
    /// at `amount` when given.
    static func noiseGate(_ threshold: Int, _ range: Int, amount: Int? = nil, rate: Int = 48_000) throws
        -> CompressorDetector.Parameters
    {
        let curve = try amount.map { try TrackCompressor.Amount($0).curve }
        let gate = try #require(NoiseGate(threshold: threshold, range: range))
        return try #require(CompressorDetector.Parameters(curve: curve, noiseGate: gate, sampleRate: rate))
    }

    /// C8 b: the push input starts at session frame 0, a grid frame, so the push and the stage have
    /// the same grid phase. A noise-gate-only stereo track at -40 dBFS and 20 dB plays the samples of
    /// the `MixReader` stage within 1e-6, and a track with the Voice EQ, a de-ess at 2,000 Hz and
    /// 40 dB, a compressor at amount 100, and the noise gate within 2e-5. Near input: the push at
    /// 19 dB plays more than 2e-5 off the stage at 20 dB in the pause. The input is noise at about
    /// -23 dBFS RMS with a pause at about -50 dBFS RMS from frame 6,000 to 14,000.
    @Test func aGatedTrackPlaysThePlayerSamples() throws {
        let frames = Self.blocks * 512
        let input = { (seed: UInt64) in
            eighthNoise(frames, seed: seed).enumerated().map { (6_000..<14_000).contains($0) ? $1 / 22 : $1 }
        }
        let package = try MixPackage()
        try package.addFile("n", channels: [input(1), input(2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 0, offset: 0, length: Frames(frames))
        let range = Frames(0)..<Frames(frames)
        let plain = try package.mix(range)
        let gate = try MixReaderNoiseGateTests.gate(-40, 20)
        let voice = try EQSectionsTests.voice.eq()
        let session = package.session
        let stage = try package.mix(range, session: MixReaderNoiseGateTests.with(gate, session, tracks: ["t1"]))
        let chain = MixReaderNoiseGateTests.with(
            gate, deess: try MixReaderDeEssTests.deess(2_000, 40),
            compressor: try MixReaderCompressorTests.compressor(100), eq: voice, session, tracks: ["t1"])
        let staged = try package.mix(range, session: chain)
        let signal = DeviceSignal(channels: plain, layout: [1, 1])
        let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
        // The largest difference of the push at `range` dB to `reference`.
        func error(_ reference: [[Float]], range: Int, full: Bool = false) throws -> Double {
            var run = SignalRun(signal)
            defer { run.ring.deallocate() }
            let eqs: [TrackID: EQSections] = full ? ["t1": EQSections(voice, sampleRate: 48_000)] : [:]
            let deesses: [TrackID: DeEssDetector.Parameters] = full ? ["t1": try Self.deess(2_000, 40)] : [:]
            run.ring.setMix(
                [ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)], eqs: eqs,
                compressors: ["t1": try Self.noiseGate(-40, range, amount: full ? 100 : nil)], deesses: deesses)
            run.run(Self.blocks)
            return run.played.largestError(to: reference, first: first, in: max(240, start)..<frames - first)
        }
        let moved = zip(plain[0], stage[0]).map { abs($0 - $1) }.max() ?? 0
        #expect(moved > 1e-3, "control: the noise gate moves the stage samples by \(moved)")
        let gateOnly = try error(stage, range: 20)
        #expect(gateOnly <= 1e-6, "C8 b: a noise-gate-only track plays \(gateOnly) off the stage")
        let withAll = try error(staged, range: 20, full: true)
        #expect(withAll <= 2e-5, "C8 b: an EQ, de-ess, compressor, and noise gate track plays \(withAll) off the stage")
        let otherRange = try error(stage, range: 19)
        #expect(otherRange > 2e-5, "near input: 19 dB plays only \(otherRange) off the stage of 20 dB")
    }

    /// C8 of run sound-preview: the level holds a burst for 0.1 to 0.2 s. A burst of two pushes at
    /// -20 dBFS between pushes at -60 dBFS still gives -20 dB after 5 quiet pushes (53 ms), in the
    /// block after the one of the burst. After 25 quiet pushes (267 ms), the level is the quiet one.
    @Test func aShortBurstStaysInTheLevel() throws {
        let samples = (0..<32 * 512).map { (5..<7).contains($0 / 512) ? Float(0.1) : 0.001 }
        var run = SignalRun(DeviceSignal(channels: [samples], layout: [1]))
        defer { run.ring.deallocate() }
        run.ring.setMix(
            [ListenTrack(id: "t1", channels: .mono(1), gain: 1)], compressors: ["t1": try Self.noiseGate(-55, 20)])
        run.run(5 + 2 + 5)
        let held = run.ring.gateLevels["t1"] ?? 0
        #expect(abs(held + 20) <= 0.5, "5 quiet pushes after the burst the level is \(held) dB, not -20")
        run.run(20)
        let quiet = run.ring.gateLevels["t1"] ?? 0
        #expect(quiet < -55, "25 quiet pushes after the burst the level is \(quiet) dB, not -60")
    }

    /// The level starts from zero when a noise gate goes off and on again. The bursts are those of
    /// `aShortBurstStaysInTheLevel`. The noise gate is off in the two pushes after the burst: the first one
    /// ramps it out. Then one push at -60 dBFS, 21 ms after the burst, gives -60 dB. Fail: -20 dB, the burst.
    @Test func aGateThatComesBackHoldsNoOldLevel() throws {
        let samples = (0..<10 * 512).map { (5..<7).contains($0 / 512) ? Float(0.1) : 0.001 }
        var run = SignalRun(DeviceSignal(channels: [samples], layout: [1]))
        defer { run.ring.deallocate() }
        let track = ListenTrack(id: "t1", channels: .mono(1), gain: 1)
        let gate = try Self.noiseGate(-55, 20)
        run.ring.setMix([track], compressors: ["t1": gate])
        run.run(7)
        let burst = run.ring.gateLevels["t1"] ?? 0
        #expect(abs(burst + 20) <= 0.5, "after the burst the level is \(burst) dB, not -20")
        run.ring.setMix([track])
        run.run(2)
        #expect(run.ring.gateLevels["t1"] == nil, "a noise gate that is off gives a level")
        run.ring.setMix([track], compressors: ["t1": gate])
        run.run(1)
        let back = run.ring.gateLevels["t1"] ?? 0
        #expect(abs(back + 60) <= 0.5, "a noise gate that comes back gives the level \(back) dB, not -60")
    }
}
