import DirigibleCore

/// The travel, the start value, and the steps of one effect value of the popover (decision 0083 D7), in
/// whole numbers: tenths of a dB for an EQ gain, and the unit of the value for each other one.
struct EffectScale: Equatable {
    let range: ClosedRange<Int>
    /// The value of a reset.
    let start: Int
    /// The value from which the bar fills; nil fills from the low end.
    var neutral: Int?
    let arrow: Int
    let shiftArrow: Int
    /// The step of a VoiceOver increment.
    let spoken: Int

    static let eqGain = EffectScale(range: -120...120, start: 0, neutral: 0, arrow: 5, shiftArrow: 30, spoken: 5)
    static let deessAmount = EffectScale(
        range: DeEss.decibelRange, start: DeEss.standard.decibels, arrow: 1, shiftArrow: 5, spoken: 1)
    static let threshold = EffectScale(
        range: NoiseGate.thresholds, start: NoiseGate.standard.threshold, arrow: 1, shiftArrow: 5, spoken: 1)
    static let gateRange = EffectScale(
        range: NoiseGate.ranges, start: NoiseGate.standard.range, arrow: 1, shiftArrow: 5, spoken: 1)
    static let compression = EffectScale(
        range: TrackCompressor.Amount.range, start: TrackCompressor.Amount.speech.value, arrow: 1, shiftArrow: 10,
        spoken: 5)
    static let matchAmount = EffectScale(
        range: 1...100, start: VoiceMatch.defaultAmount.percent, arrow: 1, shiftArrow: 10, spoken: 5)

    /// The de-ess frequency, up to the `top` that the session rate takes (`DeEssSection.frequencyTop`).
    static func frequency(top: Int) -> EffectScale {
        EffectScale(
            range: DeEss.hertzRange.lowerBound...top, start: min(DeEss.standard.hertz, top), arrow: 100,
            shiftArrow: 1_000, spoken: 100)
    }

    func clamped(_ value: Int) -> Int { min(range.upperBound, max(range.lowerBound, value)) }

    /// `value` moved by `delta`. A step stops at each end of the range.
    func stepped(_ value: Int, by delta: Int) -> Int { clamped(value + delta) }
}
