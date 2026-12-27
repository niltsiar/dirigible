import Foundation
import Testing

@testable import DirigibleAudio

/// The limits of the de-ess detector (decision 0086, criteria C2 c, C2 d, and C8 e): the memory at a
/// rate that takes no de-ess, the sums at a very high rate, and a run longer than the rings of its scratch.
extension DeEssDetectorTests {
    /// C2 d: at a rate of 1,400,000 Hz, a box of clamped frames at a Nyquist tone holds more than
    /// Int64.max / 10, so 10 x a sum overflows. The first high-pass passes the tone at a gain of 1, so
    /// both sums are box x 8^2 in fixed point, the ratio is 0 dB, and the last gain is the full cut.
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

        // Exact in Double: box x 2^46.
        let sum = Double(parameters.box) * 64 * CompressorDetector.fixedOne
        try #require(sum > Double(Int64.max) / 10)
        #expect(Double(detector.state.fullSum) == sum, "the sum of the full band: \(detector.state.fullSum)")
        #expect(Double(detector.state.highSum) == sum, "the sum of the high band: \(detector.state.highSum)")
        #expect(gains.allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1 }, "C2 d: the gains of a loud Nyquist tone")
        let last = try #require(gains.last)
        #expect(abs(last - 0.01) <= 1e-5, "a cut of 40 dB: \(last)")
    }
}
