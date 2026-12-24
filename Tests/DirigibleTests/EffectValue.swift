import DirigibleCore

@testable import DirigibleApp

/// The seven values of the effects popover that have a slider, with the numbers of the tests.
enum EffectValue: CaseIterable {
    case eqGain, deessAmount, frequency, threshold, gateRange, compression, matchAmount

    enum Power: CaseIterable { case on, bypassed, unused }

    /// The value of a used effect, three steps of a drag, and the value of a reset.
    var numbers: (from: Int, steps: [Int], reset: Int) {
        switch self {
        case .eqGain: (20, [30, 45, 60], 0)
        case .deessAmount: (12, [15, 20, 25], 10)
        case .frequency: (8_000, [8_500, 9_000, 9_500], 6_000)
        case .threshold: (-40, [-35, -30, -25], -55)
        case .gateRange: (8, [10, 12, 14], 20)
        case .compression: (30, [40, 55, 70], 50)
        case .matchAmount: (40, [50, 60, 70], 75)
        }
    }

    /// The other value of the same effect (the High gain for the EQ): of a used effect, after an edit
    /// of an agent, and of an effect that a move turns on. Nil for an effect of one value.
    var other: (used: Int, agent: Int, first: Int)? {
        switch self {
        case .eqGain: (15, 70, 0)
        case .deessAmount: (7_000, 9_000, 6_000)
        case .frequency: (14, 18, 10)
        case .threshold: (9, 13, 20)
        case .gateRange: (-45, -38, -55)
        case .compression, .matchAmount: nil
        }
    }

    /// The place of the slider in its section, from the top.
    var place: Int {
        switch self {
        case .eqGain, .frequency, .gateRange: 1
        case .deessAmount, .threshold, .compression, .matchAmount: 0
        }
    }

    /// Both ends of the range, the start value, and a middle value.
    var shown: [Int] {
        switch self {
        case .eqGain: [-120, 0, 55, 120]
        case .deessAmount: [1, 10, 21, 40]
        case .frequency: [2_000, 6_000, 9_000, 16_000]
        case .threshold: [-80, -55, -50, -20]
        case .gateRange: [1, 11, 20]
        case .compression: [1, 50, 71, 100]
        case .matchAmount: [1, 2, 25, 50, 75, 99, 100]
        }
    }

    var label: String {
        switch self {
        case .eqGain: L10n.eqLabel(.trackEQGainLabel, L10n.eqBand(.mid))
        case .deessAmount: L10n.trackDeEssAmountLabel.text
        case .frequency: L10n.trackDeEssFrequencyLabel.text
        case .threshold: L10n.trackGateThresholdLabel.text
        case .gateRange: L10n.trackGateRangeLabel.text
        case .compression: L10n.trackCompressorDial.text
        case .matchAmount: L10n.trackMatchAmount.text
        }
    }

    func text(_ number: Int) throws -> String {
        switch self {
        case .eqGain: L10n.eqGain(.slider(Double(number) / 10))
        case .deessAmount: L10n.deessAmount(number)
        case .frequency: L10n.deessFrequency(number)
        case .threshold: L10n.gateThreshold(number)
        case .gateRange: L10n.gateRange(number)
        case .compression: L10n.compressorValue(try TrackCompressor.Amount(number))
        case .matchAmount: VoiceMatch.Amount.text(number)
        }
    }

    /// Gives track `t1` the effect with this value at `number`.
    func set(_ number: Int, other: Int, bypassed: Bool, in session: inout Session) throws(SessionError) {
        switch self {
        case .eqGain:
            let mid = TrackEQ.flat.setting(TrackEQ.Gain(tenths: number)!, of: .mid)
            try session.setEQ(["t1": mid.setting(TrackEQ.Gain(tenths: other)!, of: .high).bypassed(bypassed)])
        case .deessAmount:
            try session.setDeEss(["t1": TrackDeEss(DeEss(hertz: other, decibels: number)!, isBypassed: bypassed)])
        case .frequency:
            try session.setDeEss(["t1": TrackDeEss(DeEss(hertz: number, decibels: other)!, isBypassed: bypassed)])
        case .threshold:
            let gate = NoiseGate(threshold: number, range: other)!
            try session.setNoiseGate(["t1": TrackNoiseGate(gate, isBypassed: bypassed)])
        case .gateRange:
            let gate = NoiseGate(threshold: other, range: number)!
            try session.setNoiseGate(["t1": TrackNoiseGate(gate, isBypassed: bypassed)])
        case .compression:
            let amount = try! TrackCompressor.Amount(number)
            try session.setCompressor(["t1": TrackCompressor(amount: amount, isBypassed: bypassed)])
        case .matchAmount:
            let match = try! VoiceMatch(
                amount: VoiceMatch.Amount(number)!, isBypassed: bypassed, reference: "Host",
                curve: Array(repeating: 2, count: 25), targetPowers: Array(repeating: 1, count: 25))
            try session.setMatch(["t1": match])
        }
    }

    /// Takes the effect off track `t1`.
    func clear(in session: inout Session) throws(SessionError) {
        switch self {
        case .eqGain: try session.setEQ(["t1": .flat])
        case .deessAmount, .frequency: try session.setDeEss(["t1": .off])
        case .threshold, .gateRange: try session.setNoiseGate(["t1": .off])
        case .compression: try session.setCompressor(["t1": .off])
        case .matchAmount: try session.removeMatch(tracks: ["t1"])
        }
    }
}
