import Foundation
import Testing

@testable import DirigibleAudio

/// The limits of the de-ess detector (decision 0086, criteria C2 c and C2 d): the memory at a rate that
/// takes no de-ess, and the sums at a very high rate.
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
}
