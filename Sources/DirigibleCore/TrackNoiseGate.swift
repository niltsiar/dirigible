import Foundation

/// A noise gate (decision 0088): a downward expander of ratio 1:4 under `threshold` dBFS, with a
/// cut of at most `range` dB.
public struct NoiseGate: Hashable, Sendable {
    public static let thresholds = -80...(-20)
    public static let ranges = 1...20
    public static let standard = NoiseGate(threshold: -55, range: 20)!
    public let threshold: Int
    public let range: Int

    /// Nil when a value is outside its range.
    public init?(threshold: Int, range: Int) {
        guard Self.thresholds.contains(threshold), Self.ranges.contains(range) else { return nil }
        (self.threshold, self.range) = (threshold, range)
    }
}

/// The noise gate of a track (decision 0088): off, or a `NoiseGate` value with a bypass. Only the
/// checked init of `NoiseGate` makes a value, so each stored value is in range.
public struct TrackNoiseGate: Hashable, Sendable {
    /// Nil when the noise gate is off.
    public let value: NoiseGate?
    /// A bypassed noise gate keeps its value, and the mix plays the track with no noise gate. `off`
    /// is never bypassed.
    public let isBypassed: Bool

    /// The value that the mix plays: nil when the noise gate is off or bypassed.
    public var played: NoiseGate? { isBypassed ? nil : value }

    public init(_ value: NoiseGate?, isBypassed: Bool = false) {
        self.value = value
        self.isBypassed = isBypassed && value != nil
    }

    /// The noise gate of a new track.
    public static let off = TrackNoiseGate(nil)

    /// This noise gate with the given values changed and the others kept. An `off` noise gate starts
    /// from `NoiseGate.standard`, so a change with no value turns it on at the standard value. Nil
    /// when a value is outside its range.
    public func changed(threshold: Int? = nil, range: Int? = nil) -> TrackNoiseGate? {
        let base = value ?? .standard
        guard let changed = NoiseGate(threshold: threshold ?? base.threshold, range: range ?? base.range) else {
            return nil
        }
        return TrackNoiseGate(changed, isBypassed: isBypassed)
    }
}
