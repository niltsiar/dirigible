import Foundation

/// The EQ of a track (decision 0083 D1): a high-pass and the low, mid, and high bands. Each value is
/// a whole number of steps (1 Hz, 0.1 dB, Q 0.01), so a value compares and prints exactly. Only the
/// checked init makes one, so each stored value is in the range of its band.
public struct TrackEQ: Hashable, Sendable {
    /// A band gain in steps of 0.1 dB, from -12.0 to +12.0 dB: the cap of the match curve (0074 D3).
    public struct Gain: Hashable, Sendable {
        public let tenths: Int

        /// Nil outside -120 to 120.
        public init?(tenths: Int) {
            guard (-120...120).contains(tenths) else { return nil }
            self.tenths = tenths
        }

        public static let zero = Gain(tenths: 0)!
        public var decibels: Double { Double(tenths) / 10 }
    }

    /// A Q in steps of 0.01, from 0.50 to 3.00. A low peak takes `lowPeakQLimit` at most.
    public struct Q: Hashable, Sendable {
        public let hundredths: Int

        /// Nil outside 50 to 300.
        public init?(hundredths: Int) {
            guard (50...300).contains(hundredths) else { return nil }
            self.hundredths = hundredths
        }

        public var value: Double { Double(hundredths) / 100 }
    }

    /// The high-pass: one Butterworth section, 12 dB per octave, at a whole frequency.
    public struct HighPass: Hashable, Sendable {
        public let hertz: Int

        /// Nil outside 40 to 400 Hz.
        public init?(hertz: Int) {
            guard (40...400).contains(hertz) else { return nil }
            self.hertz = hertz
        }
    }

    /// The mid band: a peak.
    public struct Peak: Hashable, Sendable {
        public let hertz: Int
        public let gain: Gain
        public let q: Q

        public init(hertz: Int, gain: Gain, q: Q) {
            (self.hertz, self.gain, self.q) = (hertz, gain, q)
        }
    }

    /// The low or the high band: a shelf with slope 1 and no Q, or a peak with its Q.
    public struct Band: Hashable, Sendable {
        public enum Shape: Hashable, Sendable {
            case shelf
            case peak(Q)
        }

        public let hertz: Int
        public let gain: Gain
        public let shape: Shape

        public init(hertz: Int, gain: Gain, shape: Shape) {
            (self.hertz, self.gain, self.shape) = (hertz, gain, shape)
        }
    }

    /// The band that the init refuses. The raw value is the attribute of `<eq>` (decision 0083 D6).
    public enum Field: String, Error, Sendable {
        case low, mid, high
    }

    /// The frequency range of each band, in Hz. The low peak Q limit and the mid floor keep the cut
    /// length of the stage at or under 0.7 x the match context (decision 0083 D1 and D2).
    public static let lowHertz = 60...500
    public static let midHertz = 250...8_000
    public static let highHertz = 2_000...16_000
    public static let lowPeakQLimit = Q(hundredths: 80)!

    /// Nil when the high-pass is off.
    public let highPass: HighPass?
    public let low: Band
    public let mid: Peak
    public let high: Band
    /// A bypassed EQ keeps each value, and the mix plays the track with no EQ. The flat values are
    /// never bypassed, so a bypass on them is `flat` and writes no element (decision 0083 D1 and D6).
    public let isBypassed: Bool

    /// Throws the band whose frequency is outside its range, and `low` for a low peak with a Q over
    /// `lowPeakQLimit`.
    public init(highPass: HighPass?, low: Band, mid: Peak, high: Band, isBypassed: Bool = false) throws(Field) {
        guard Self.lowHertz.contains(low.hertz) else { throw .low }
        if case .peak(let q) = low.shape, q.hundredths > Self.lowPeakQLimit.hundredths { throw .low }
        guard Self.midHertz.contains(mid.hertz) else { throw .mid }
        guard Self.highHertz.contains(high.hertz) else { throw .high }
        let flat = highPass == nil && low == Self.flatLow && mid == Self.flatMid && high == Self.flatHigh
        (self.highPass, self.low, self.mid, self.high) = (highPass, low, mid, high)
        self.isBypassed = isBypassed && !flat
    }

    private static let flatLow = Band(hertz: 100, gain: .zero, shape: .shelf)
    private static let flatMid = Peak(hertz: 1_000, gain: .zero, q: Q(hundredths: 100)!)
    private static let flatHigh = Band(hertz: 8_000, gain: .zero, shape: .shelf)

    /// The EQ of a new track: no high-pass, and each band at 0 dB, so it plays as no EQ.
    public static let flat = try! TrackEQ(highPass: nil, low: flatLow, mid: flatMid, high: flatHigh)

    /// True when the EQ is not flat and not bypassed. `EQSections` still decides which bands make a
    /// section, so an EQ that plays can make no section.
    public var plays: Bool { !isBypassed && self != .flat }

    /// The presets of the app and the CLI. A preset sets values; the session stores no preset name.
    public enum Preset: String, CaseIterable, Sendable {
        case flat, voice, phone, warm

        public var eq: TrackEQ {
            switch self {
            case .flat: TrackEQ.flat
            case .voice:
                TrackEQ.steps(highPass: 80, low: (200, -20, nil), mid: (3_000, 20, 100), high: (10_000, 20, nil))
            case .phone:
                TrackEQ.steps(highPass: 300, low: (100, 0, nil), mid: (1_500, 40, 70), high: (3_400, -120, nil))
            case .warm:
                TrackEQ.steps(highPass: 60, low: (150, 30, nil), mid: (2_500, -15, 100), high: (8_000, -20, nil))
            }
        }
    }

    /// A value in range from its steps: each band as (Hz, tenths of a dB, hundredths of a Q), with
    /// no Q for a shelf.
    private static func steps(
        highPass: Int?, low: (Int, Int, Int?), mid: (Int, Int, Int), high: (Int, Int, Int?)
    ) -> TrackEQ {
        func band(_ value: (Int, Int, Int?)) -> Band {
            let gain = Gain(tenths: value.1)!
            guard let q = value.2 else { return Band(hertz: value.0, gain: gain, shape: .shelf) }
            return Band(hertz: value.0, gain: gain, shape: .peak(Q(hundredths: q)!))
        }
        let peak = Peak(hertz: mid.0, gain: Gain(tenths: mid.1)!, q: Q(hundredths: mid.2)!)
        let pass = highPass.map { HighPass(hertz: $0)! }
        return try! TrackEQ(highPass: pass, low: band(low), mid: peak, high: band(high))
    }
}
