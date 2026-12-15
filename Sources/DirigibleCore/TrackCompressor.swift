import Foundation

/// The compressor of a track (decision 0084 D1): off, or one amount with a bypass. Only the checked
/// init of `Amount` makes an amount, so each stored value is in range.
public struct TrackCompressor: Hashable, Sendable {
    /// The dial value: a whole number from 1 to 100.
    public struct Amount: Hashable, Sendable {
        public static let range = 1...100
        public let value: Int

        /// Throws the value when it is outside `range`.
        public init(_ value: Int) throws(OutOfRange) {
            guard Self.range.contains(value) else { throw OutOfRange(amount: value) }
            self.value = value
        }

        /// T = -12 - 0.24 a dBFS RMS, R = 1 + 3 a / 100, a 6 dB knee, and a makeup of half the
        /// static reduction at -20 dBFS RMS, at most 6 dB. No reference gives this map.
        public var curve: Curve {
            let amount = Double(value)
            let (threshold, ratio, knee) = (-12 - 0.24 * amount, 1 + 3 * amount / 100, 6.0)
            // The soft knee of Giannoulis, Massberg, and Reiss (2012, Eq. 4) at -20 dBFS RMS.
            let over = -20 - threshold
            var reduction = 0.0
            if 2 * over > knee {
                reduction = (1 - 1 / ratio) * over
            } else if 2 * over >= -knee {
                reduction = (1 - 1 / ratio) * (over + knee / 2) * (over + knee / 2) / (2 * knee)
            }
            return Curve(threshold: threshold, ratio: ratio, knee: knee, makeup: min(reduction / 2, 6))
        }
    }

    /// The refusal of an amount outside `Amount.range`: it names the amount.
    public struct OutOfRange: Error, Hashable, Sendable {
        public let amount: Int
    }

    /// The static curve of an amount, in dB.
    public struct Curve: Hashable, Sendable {
        /// The threshold in dBFS RMS.
        public let threshold: Double
        public let ratio: Double
        /// The width of the soft knee.
        public let knee: Double
        public let makeup: Double
    }

    /// Nil when the compressor is off.
    public let amount: Amount?
    /// A bypassed compressor keeps its amount, and the mix plays the track with no compressor.
    /// `off` is never bypassed.
    public let isBypassed: Bool

    /// The amount that the mix plays: nil when the compressor is off or bypassed.
    public var playedAmount: Amount? { isBypassed ? nil : amount }

    public init(amount: Amount?, isBypassed: Bool = false) {
        self.amount = amount
        self.isBypassed = isBypassed && amount != nil
    }

    /// The compressor of a new track.
    public static let off = TrackCompressor(amount: nil)
}
