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
            var largest = 0.0
            for frame in max(240, start)..<frames - first {
                let left = Double(run.played.left[first + frame]) - Double(reference[0][frame])
                let right = Double(run.played.right[first + frame]) - Double(reference[1][frame])
                largest = max(largest, abs(left), abs(right))
            }
            return largest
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

    /// C8 f: after a push of -70 dBFS noise that follows 200 ms of the same noise, the ring gives a
    /// cut of 19.0 dB or more for a noise gate at -55 dBFS and 20 dB, and no compressor value for
    /// that track. A track with no noise gate gives no cut: a dry track, and a compressor-only
    /// track. A word of an older generation gives no value.
    @Test func thePushGivesTheNoiseGateCut() throws {
        let blocks = 20
        let noise = MixReaderNoiseGateTests.noise(-70, frames: blocks * 512)
        var run = SignalRun(DeviceSignal(channels: [noise], layout: [1]))
        defer { run.ring.deallocate() }
        let tracks = ["t1", "t2", "t3"].map { ListenTrack(id: TrackID($0), channels: .mono(1), gain: 1) }
        let gate = try Self.noiseGate(-55, 20)
        run.ring.setMix(tracks, compressors: ["t1": gate, "t3": try Self.compressor(100)])
        run.run(blocks)
        let cuts = run.ring.gateReductions
        let value = try #require(cuts["t1"], "C8 f: the gated track has a value: \(cuts)")
        #expect(value >= 19, "C8 f: the noise gives a cut of \(value) dB, not 19.0 dB or more")
        #expect(cuts["t2"] == nil && cuts["t3"] == nil, "C8 f: a track with no noise gate gives a value: \(cuts)")
        let reductions = run.ring.reductions
        #expect(reductions["t1"] == nil, "C8 f: a noise-gate-only track gives a compressor value: \(reductions)")
        #expect(reductions["t3"] != nil, "control: the compressor-only track gives no compressor value")
        run.ring.setMix([])
        run.ring.setMix([tracks[0]], compressors: ["t1": gate])
        #expect(run.ring.gateReductions["t1"] == nil, "C8 f: a word of an older generation gives a value")
    }
}
