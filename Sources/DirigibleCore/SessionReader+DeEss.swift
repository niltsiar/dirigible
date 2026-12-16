import Foundation

extension TrackDeEss {
    /// `<deess hz decibels>` in `<track>` with an optional `bypassed` (decision 0086), from
    /// `deessSessionVersion` on. Each value is ASCII digits only, not an `Int` parse: "+10" and " 10"
    /// are refused. The checked init of `DeEss` owns the ranges.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        func invalid(_ attribute: String) -> SessionFileError { .invalidValue(element: "deess", attribute: attribute) }
        func digits(_ attribute: String) throws(SessionFileError) -> Int {
            let text = try node.string(attribute)
            guard !text.isEmpty, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int(text) else {
                throw invalid(attribute)
            }
            return value
        }
        guard version >= deessSessionVersion else { throw invalid("version") }
        let hertz = try digits("hz")
        let decibels = try digits("decibels")
        guard DeEss.hertzRange.contains(hertz) else { throw invalid("hz") }
        guard let value = DeEss(hertz: hertz, decibels: decibels) else { throw invalid("decibels") }
        self.init(value, isBypassed: try node.flag("bypassed", since: deessSessionVersion, version: version))
    }
}
