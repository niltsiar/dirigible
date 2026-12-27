import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a voice match (decision 0074 D3): the checked init, the gains at an amount
/// with the K-weighted loudness offset, and the extremes of the popover.
struct VoiceMatchTests {
    static let flat = [Double](repeating: 1, count: ThirdOctave.bandCount)

    static func match(
        _ curve: [Double], target: [Double] = flat, amount: Int = 75, bypassed: Bool = false,
        reference: String = "Host 01"
    ) throws -> VoiceMatch {
        try VoiceMatch(
            amount: #require(VoiceMatch.Amount(amount)), isBypassed: bypassed, reference: reference, curve: curve,
            targetPowers: target)
    }

    /// A curve of 0 dB with `gains` at the given bands.
    static func curve(_ gains: [Int: Double]) -> [Double] {
        (0..<ThirdOctave.bandCount).map { gains[$0] ?? 0 }
    }

    /// The K-weighted power of `target` through `gains`, in dB against the power with no gain.
    static func weightedChange(_ gains: ThirdOctave.Gains, _ target: [Double]) -> Double {
        let weights = ThirdOctave.centers.map(VoiceMatch.kWeight)
        var (through, plain) = (0.0, 0.0)
        for band in 0..<ThirdOctave.bandCount {
            through += weights[band] * target[band] * pow(10, gains.decibels[band] / 10)
            plain += weights[band] * target[band]
        }
        return 10 * log10(through / plain)
    }

    /// C6, the pure part: the gains at amounts 1, 50, and 100 keep the K-weighted power of the
    /// target bands within 0.01 dB, also for a target with power in one band only (then that band
    /// gets 0 dB), a target of zeros, and a target at the top of the Double range.
    @Test func offsetKeepsTheWeightedPower() throws {
        var random = SplitMix(seed: 74_006)
        for _ in 0..<50 {
            let curve = (0..<ThirdOctave.bandCount).map { _ in Double.random(in: -12...12, using: &random) }
            let target = (0..<ThirdOctave.bandCount).map { _ in pow(10, Double.random(in: -6...0, using: &random)) }
            let match = try Self.match(curve, target: target)
            for percent in [1, 50, 100] {
                let amount = try #require(VoiceMatch.Amount(percent))
                let change = Self.weightedChange(match.gains(at: amount), target)
                #expect(abs(change) < 0.01, "amount \(percent): \(change) dB")
            }
        }
        let curve = Self.curve([2: 9, 12: -7.5, 20: 4])
        let amount = try #require(VoiceMatch.Amount(100))
        for band in [2, 12, 20] {
            let gains = try Self.match(curve, target: Self.curve([band: 0.3])).gains(at: amount)
            #expect(abs(gains.decibels[band]) < 1e-9, "band \(band): \(gains.decibels[band])")
        }
        let silent = try Self.match(curve, target: Self.curve([:])).gains(at: amount)
        #expect(silent.decibels == curve, "a target of zeros gets no offset")
        let huge = [Double](repeating: .greatestFiniteMagnitude, count: ThirdOctave.bandCount)
        #expect(abs(Self.weightedChange(try Self.match(curve, target: huge).gains(at: amount), Self.flat)) < 0.01)
    }

    /// A match plays the gains at its amount; the same match bypassed plays nothing.
    @Test func playedGainsAreTheGainsAtTheAmountUnlessBypassed() throws {
        let curve = Self.curve([4: 8.4, 18: -6.2])
        let match = try Self.match(curve, target: Self.curve([4: 1]), amount: 60)
        #expect(match.plays, "not bypassed")
        #expect(match.playedGains == match.gains(at: match.amount), "not bypassed")
        let bypassed = try Self.match(curve, target: Self.curve([4: 1]), amount: 60, bypassed: true)
        #expect(!bypassed.plays, "bypassed")
        #expect(bypassed.playedGains == nil, "bypassed")
    }
}
