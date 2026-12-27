import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The level ride rules of a measure group with no reference, on step arrays with no audio.
extension LevelRideTests {
    /// A non-finite sample empties the steps of the meter, so no gain comes from it.
    @Test func nonFiniteStepsGiveNoCurve() throws {
        var meter = try #require(LoudnessMeter(sampleRate: 48_000, layout: .mono, keepsSteps: true))
        meter.feed(try pcmBuffer([sine(seconds: 2, rate: 48_000).map { $0 * 0.1 }]))
        #expect(LevelRide.standard.gains(try #require(meter.stepMeanSquares)) != nil, "control")
        meter.feed(try pcmBuffer([[.nan] + [Float](repeating: 0.1, count: 47_999)]))
        #expect(LevelRide.standard.gains(try #require(meter.stepMeanSquares)) == nil)
    }
}
