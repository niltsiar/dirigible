import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The magnitude in dB of the cookbook `sections` at `frequency`.
private func cookbookDecibels(_ sections: [[Double]], at frequency: Double, rate: Double) -> Double {
    let w = 2 * Double.pi * frequency / rate
    let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
    return sections.reduce(0) { sum, k in
        let (topReal, topImaginary) = (k[0] + k[1] * c1 + k[2] * c2, k[1] * s1 + k[2] * s2)
        let (bottomReal, bottomImaginary) = (1 + k[3] * c1 + k[4] * c2, k[3] * s1 + k[4] * s2)
        let top = topReal * topReal + topImaginary * topImaginary
        return sum + 10 * log10(top / (bottomReal * bottomReal + bottomImaginary * bottomImaginary))
    }
}

/// C11 f of run track-eq (decision 0083 D5): through `setMix`, the design queue of the Listener,
/// and the push, the record monitor plays the EQ of each track. The 5 kHz level of `ToneFeed` is
/// the magnitude of the match cascade and of the cookbook EQ sections at 5 kHz, at gain 0.5.
extension ListenerTests {
    static func level(_ match: ThirdOctave.Gains?, _ spec: Spec, rate: Double) -> Double {
        let eq = cookbookDecibels(spec.sections(rate: Int(rate)), at: 5_000, rate: rate)
        let cascade = match.map { cascadeDecibels(MatchCascade(gains: $0, sampleRate: rate), at: 5_000, rate: rate) }
        return eq + (cascade ?? 0) + 20 * log10(0.5)
    }
}
