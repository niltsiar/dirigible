import Foundation

extension TrackEQ {
    /// `<eq low mid high>` with an optional `highPass` and `bypassed` (decision 0083 D6), from
    /// `eqSessionVersion` on. The reader parses ASCII digits, not a `Double`: a frequency is a whole
    /// number, a gain has one decimal, and a Q has two. The checked inits own each range, and a
    /// refusal names the attribute.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        guard version >= eqSessionVersion else { throw .invalidValue(element: "eq", attribute: "version") }
        func invalid(_ attribute: String) -> SessionFileError { .invalidValue(element: "eq", attribute: attribute) }
        func parts(of attribute: String) throws(SessionFileError) -> [Substring] {
            try node.string(attribute).split(separator: " ", omittingEmptySubsequences: false)
        }
        func band(_ attribute: String) throws(SessionFileError) -> Band {
            let words = try parts(of: attribute)
            let shape: Band.Shape
            switch (words[0], words.count) {
            case ("shelf", 3): shape = .shelf
            case ("peak", 4):
                guard let q = Self.q(words[3]) else { throw invalid(attribute) }
                shape = .peak(q)
            default: throw invalid(attribute)
            }
            guard let hertz = Self.whole(words[1]), let gain = Self.gain(words[2]) else { throw invalid(attribute) }
            return Band(hertz: hertz, gain: gain, shape: shape)
        }
        let low = try band("low")
        let mid = try parts(of: "mid")
        guard mid.count == 3, let hertz = Self.whole(mid[0]), let gain = Self.gain(mid[1]), let q = Self.q(mid[2])
        else { throw invalid("mid") }
        let high = try band("high")
        let highPass = try node.optionalString("highPass").map { text throws(SessionFileError) in
            guard let hertz = Self.whole(text[...]), let pass = HighPass(hertz: hertz) else {
                throw invalid("highPass")
            }
            return pass
        }
        let isBypassed = try node.flag("bypassed", since: eqSessionVersion, version: version)
        do throws(Field) {
            try self.init(
                highPass: highPass, low: low, mid: Peak(hertz: hertz, gain: gain, q: q), high: high,
                isBypassed: isBypassed)
        } catch {
            throw invalid(error.rawValue)
        }
    }

    /// A whole number of ASCII digits, else nil.
    private static func whole(_ text: Substring) -> Int? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(text)
    }

    /// Tenths of a dB from "-3.0" or "12.0": an optional minus, digits, a point, and one digit.
    private static func gain(_ text: Substring) -> Gain? {
        guard let match = text.wholeMatch(of: /(-?)([0-9]{1,3})\.([0-9])/), let units = Int(match.2),
            let tenth = Int(match.3)
        else { return nil }
        let tenths = units * 10 + tenth
        return Gain(tenths: match.1.isEmpty ? tenths : -tenths)
    }

    /// Hundredths from "1.40": one digit, a point, and two digits.
    private static func q(_ text: Substring) -> Q? {
        guard let match = text.wholeMatch(of: /([0-9])\.([0-9]{2})/), let units = Int(match.1),
            let hundredths = Int(match.2)
        else { return nil }
        return Q(hundredths: units * 100 + hundredths)
    }
}
