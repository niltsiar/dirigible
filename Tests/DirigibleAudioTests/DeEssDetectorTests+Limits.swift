import Foundation
import Testing

@testable import DirigibleAudio

/// The limits of the de-ess detector (decision 0086, criteria C2 c, C2 d, and C8 e): the memory at a
/// rate that takes no de-ess, the sums at a very high rate, and a run longer than the rings of its scratch.
extension DeEssDetectorTests {
    /// C2 c: the corner of a de-ess is at least 2,000 Hz, so a rate with `cornerLimit(rate:)` under
    /// that has no de-ess and no memory (the split design is not stable there). From 4,445 Hz, M_d
    /// is at most the memory of the compressor. Near input: 4,445 Hz.
    @Test func noDeEssRateHasNoMemory() {
        for rate in [3_000, 4_001, 4_444] {
            #expect(DeEssDetector.memory(sampleRate: rate) == 0, "\(rate) Hz")
        }
        for rate in [4_445, 8_000, 22_050] {
            let memory = DeEssDetector.memory(sampleRate: rate)
            #expect(memory > 0 && memory <= CompressorDetector.memory(sampleRate: rate), "\(rate) Hz: \(memory)")
        }
    }

    /// C2 d: 10 x the high-band sum does not trap at a rate of 1,400,000 Hz, where a box of full-scale
    /// frames at a Nyquist tone holds more than Int64.max / 10. The gains stay finite and in (0, 1].
    @Test func theSumsDoNotOverflowAtAVeryHighRate() throws {
        let rate = 1_400_000
        let parameters = try #require(DeEssDetector.Parameters(hertz: 2_000, decibels: 40, sampleRate: rate))
        let scratch = DeEssDetector.Scratch.allocate(sampleRate: rate)
        defer { scratch.deallocate() }
        var detector = DeEssDetector(parameters: parameters, scratch: scratch)
        let frames = 2 * parameters.box
        var left = (0..<frames).map { $0.isMultiple(of: 2) ? Float(10) : -10 }
        var right = left
        var gains = [Float](repeating: .nan, count: frames)

        detector.run(&left, &right, count: frames, gains: &gains)

        #expect(gains.allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1 }, "C2 d: the gains of a loud Nyquist tone")
        #expect(gains.last.map { $0 < 1 } == true, "C2 d: the tone gets a cut")
    }

    /// C8 e: a run of 3,000 frames on a scratch with the rings of the record monitor (the box and 512
    /// frames, as `ListenMix` makes them) writes no value past a ring, and gives the bits of the run on
    /// a scratch with the rings of the render (the box and 4,096 frames).
    @Test func aRunLongerThanTheRingsStaysInThem() throws {
        let (rate, frames, guarded) = (48_000, 3_000, 4_096)
        let parameters = try #require(DeEssDetector.Parameters(hertz: 6_000, decibels: 40, sampleRate: rate))
        let box = parameters.box
        let sentinel = Int64.min
        let ring = box + ListenEQ.chunkLimit
        let (full, high) = (
            UnsafeMutablePointer<Int64>.allocate(capacity: ring + guarded),
            UnsafeMutablePointer<Int64>.allocate(capacity: ring + guarded)
        )
        defer {
            full.deallocate()
            high.deallocate()
        }
        full.initialize(repeating: 0, count: ring)
        high.initialize(repeating: 0, count: ring)
        (full + ring).initialize(repeating: sentinel, count: guarded)
        (high + ring).initialize(repeating: sentinel, count: guarded)
        let wide = DeEssDetector.Scratch.allocate(sampleRate: rate)
        defer { wide.deallocate() }
        let narrow = DeEssDetector.Scratch(
            boxLimit: box, frameLimit: ListenEQ.chunkLimit, split: wide.split, fullPowers: full, highPowers: high,
            fullSums: wide.fullSums, highSums: wide.highSums, lows: wide.lows, highs: wide.highs,
            firsts: wide.firsts, levels: wide.levels, gains: wide.gains, picked: wide.picked, work: wide.work,
            result: wide.result)
        let signal = seededNoise(frames: 2 * frames, level: 0.5, seed: 9)
        func run(_ scratch: DeEssDetector.Scratch) -> [Float] {
            scratch.split.update(repeating: 0, count: 16)
            var detector = DeEssDetector(parameters: parameters, scratch: scratch)
            var left = Array(signal[0..<frames])
            var right = Array(signal[frames...])
            var gains = [Float](repeating: .nan, count: frames)
            detector.run(&left, &right, count: frames, gains: &gains)
            return gains + left + right
        }

        let kept = run(narrow)
        #expect((0..<guarded).allSatisfy { (full + ring)[$0] == sentinel && (high + ring)[$0] == sentinel })
        #expect(kept == run(wide), "C8 e: the blocks of 512 frames give the bits of the blocks of 4,096")
        #expect(kept.prefix(frames).contains { $0 < 1 }, "C8 e: the noise gets a cut")
    }
}
