import Foundation
import Testing

@testable import DirigibleAudio

/// The limits of the de-ess detector (decision 0086, criterion C2): the memory at a rate that takes no
/// de-ess.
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
}
