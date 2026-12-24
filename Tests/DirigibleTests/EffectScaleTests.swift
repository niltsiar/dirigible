import Testing

@testable import DirigibleApp

/// The table of the effect sliders (criterion C1 of run ui-polish-release-9). An EQ gain is in tenths
/// of a dB; each other value is a whole number of its unit.
struct EffectScaleTests {
    @Test func eachValueHasItsStepsAndItsStart() {
        let expected: [(name: String, scale: EffectScale, value: EffectScale)] = [
            (
                "EQ gain", .eqGain,
                EffectScale(range: -120...120, start: 0, neutral: 0, arrow: 5, shiftArrow: 30, spoken: 5)
            ),
            ("De-ess Amount", .deessAmount, EffectScale(range: 1...40, start: 10, arrow: 1, shiftArrow: 5, spoken: 1)),
            (
                "Frequency", .frequency(top: 16_000),
                EffectScale(range: 2_000...16_000, start: 6_000, arrow: 100, shiftArrow: 1_000, spoken: 100)
            ),
            (
                "Frequency at 11,025 Hz", .frequency(top: 4_961),
                EffectScale(range: 2_000...4_961, start: 4_961, arrow: 100, shiftArrow: 1_000, spoken: 100)
            ),
            ("Threshold", .threshold, EffectScale(range: -80...(-20), start: -55, arrow: 1, shiftArrow: 5, spoken: 1)),
            ("Range", .gateRange, EffectScale(range: 1...20, start: 20, arrow: 1, shiftArrow: 5, spoken: 1)),
            ("Compression", .compression, EffectScale(range: 1...100, start: 50, arrow: 1, shiftArrow: 10, spoken: 5)),
            ("Match Amount", .matchAmount, EffectScale(range: 1...100, start: 75, arrow: 1, shiftArrow: 10, spoken: 5)),
        ]
        for (name, scale, value) in expected { #expect(scale == value, "\(name)") }
    }

    /// A step stops at each end. A stored value over the top of the range (a de-ess frequency from a
    /// session of a higher rate) comes back into it.
    @Test func aStepStopsAtTheEnds() {
        let gain = EffectScale.eqGain
        #expect(gain.stepped(0, by: 5) == 5 && gain.stepped(0, by: -30) == -30)
        #expect(gain.stepped(118, by: 5) == 120 && gain.stepped(-100, by: -30) == -120)
        #expect(gain.stepped(120, by: 5) == 120 && gain.stepped(-120, by: -5) == -120)
        #expect(EffectScale.frequency(top: 4_961).stepped(16_000, by: -100) == 4_961)
    }
}
