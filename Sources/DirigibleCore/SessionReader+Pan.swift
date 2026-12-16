import Foundation

extension XMLElement {
    /// `pan` on `<track>` from `panSessionVersion` on (decision 0085 D7); a missing one is the center.
    /// The value is an optional `-` and ASCII digits, not an `Int` parse: "+5" and " 5" are refused.
    /// The checked init owns the range.
    func pan(version: Int) throws(SessionFileError) -> TrackPan {
        guard let text = optionalString("pan") else { return .center }
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        guard version >= panSessionVersion, !digits.isEmpty, digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
            let value = Int(text), let pan = try? TrackPan(value)
        else { throw .invalidValue(element: "track", attribute: "pan") }
        return pan
    }
}
