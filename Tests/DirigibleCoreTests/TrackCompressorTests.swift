import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track compressor (decision 0084 D1, criterion C1): the amount keeps each
/// range end and refuses the next step with the amount, a new track has `off`, a bypass of `off`
/// is `off`, and each amount gives the curve of the record.
struct TrackCompressorTests {
    /// C1: 1 and 100 are amounts; 0 and 101 throw, and the refusal names the amount.
    @Test func theAmountRefusesTheNextStepWithTheAmount() throws {
        #expect(try TrackCompressor.Amount(1).value == 1)
        #expect(try TrackCompressor.Amount(100).value == 100)
        for refused in [0, 101, -1] {
            #expect(throws: TrackCompressor.OutOfRange(amount: refused)) { try TrackCompressor.Amount(refused) }
        }
    }

    /// C1: a new track has `off`: no amount and no bypass.
    @Test func aNewTrackHasNoCompressor() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        let compressor = try #require(session.track("a")?.compressor)
        #expect(compressor == .off)
        #expect(compressor.amount == nil && !compressor.isBypassed)
    }

    /// C1: a bypass of `off` is `off`; a bypassed amount keeps the amount and the bypass.
    @Test func aBypassOfOffIsOff() throws {
        #expect(TrackCompressor(amount: nil, isBypassed: true) == .off)
        let amount = try TrackCompressor.Amount(50)
        let bypassed = TrackCompressor(amount: amount, isBypassed: true)
        #expect(bypassed.amount == amount && bypassed.isBypassed)
        #expect(bypassed != TrackCompressor(amount: amount))
    }

    /// C1: amount a gives T = -12 - 0.24 a dBFS, R = 1 + 3 a / 100, a 6 dB knee, and a makeup of
    /// half the static reduction at -20 dBFS RMS, at most 6 dB (record 0084 D1).
    @Test func eachAmountGivesTheCurveOfTheRecord() throws {
        // (amount, threshold, ratio, makeup)
        let wanted: [(Int, Double, Double, Double)] = [
            (1, -12.24, 1.03, 0), (50, -24.0, 2.5, 1.2), (100, -36.0, 4.0, 6.0),
        ]
        for (amount, threshold, ratio, makeup) in wanted {
            let curve = try TrackCompressor.Amount(amount).curve
            #expect(abs(curve.threshold - threshold) <= 1e-9, "amount \(amount): threshold \(curve.threshold)")
            #expect(abs(curve.ratio - ratio) <= 1e-9, "amount \(amount): ratio \(curve.ratio)")
            #expect(abs(curve.makeup - makeup) <= 1e-9, "amount \(amount): makeup \(curve.makeup)")
            #expect(curve.knee == 6, "amount \(amount): knee \(curve.knee)")
        }
    }
}
