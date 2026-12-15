import Foundation

/// The pan of a track (decision 0085 D1): a whole position from -100 (left) to 100 (right). Only the
/// checked init makes a value, so each stored value is in range.
public struct TrackPan: Hashable, Sendable {
    public static let range = -100...100
    public let position: Int

    /// The refusal of a position outside `range`: it names the position.
    public struct OutOfRange: Error, Hashable, Sendable {
        public let position: Int
    }

    /// Throws the position when it is outside `range`.
    public init(_ position: Int) throws(OutOfRange) {
        guard Self.range.contains(position) else { throw OutOfRange(position: position) }
        self.position = position
    }

    /// The pan of a new track.
    public static let center = TrackPan(unchecked: 0)

    private init(unchecked position: Int) {
        self.position = position
    }

    /// The factor of each channel (decision 0085 D2). A mono track gets a constant-power pan with
    /// unity at the center; a stereo track gets a balance. Both read |p| only, so p and -p give the
    /// same pair swapped, bit for bit, and the far side of a hard pan is exactly 0.
    public func factors(for layout: ChannelLayout) -> (left: Double, right: Double) {
        let distance = Double(abs(position))
        let (near, far): (Double, Double)
        switch layout {
        case .mono:
            let angle = distance * Double.pi / 400
            near = 2.0.squareRoot() * sin(Double.pi / 4 + angle)
            far = 2.0.squareRoot() * sin(Double.pi / 4 - angle)
        case .stereo:
            (near, far) = (1, 1 - distance / 100)
        }
        return position <= 0 ? (near, far) : (far, near)
    }
}
