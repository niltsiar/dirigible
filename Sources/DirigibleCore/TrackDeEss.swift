import Foundation

/// The de-ess of a track (decision 0086): off, or a `DeEss` value with a bypass. Only the checked
/// init of `DeEss` makes a value, so each stored value is in range.
public struct TrackDeEss: Hashable, Sendable {
    /// Nil when the de-ess is off.
    public let value: DeEss?
    /// A bypassed de-ess keeps its value, and the mix plays the track with no de-ess. `off` is never
    /// bypassed.
    public let isBypassed: Bool

    /// The value that the mix plays: nil when the de-ess is off or bypassed.
    public var played: DeEss? { isBypassed ? nil : value }

    public init(_ value: DeEss?, isBypassed: Bool = false) {
        self.value = value
        self.isBypassed = isBypassed && value != nil
    }

    /// The de-ess of a new track.
    public static let off = TrackDeEss(nil)

    /// This de-ess with the given values changed and the others kept. An `off` de-ess starts from
    /// `DeEss.standard`, so a change with no value turns it on at the standard value. Nil when a
    /// value is outside its range.
    public func changed(hertz: Int? = nil, decibels: Int? = nil) -> TrackDeEss? {
        let base = value ?? .standard
        guard let changed = DeEss(hertz: hertz ?? base.hertz, decibels: decibels ?? base.decibels) else { return nil }
        return TrackDeEss(changed, isBypassed: isBypassed)
    }
}
