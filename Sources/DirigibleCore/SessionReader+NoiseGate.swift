import Foundation

extension TrackNoiseGate {
    /// `<noisegate threshold range>` in `<track>` with an optional `bypassed` (decision 0088 D8), from
    /// `noiseGateSessionVersion` on. Each value is an optional "-" and ASCII digits, not an `Int` parse:
    /// "+20" and " -55" are refused. The checked init of `NoiseGate` owns the ranges.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        func invalid(_ attribute: String) -> SessionFileError {
            .invalidValue(element: "noisegate", attribute: attribute)
        }
        func whole(_ attribute: String) throws(SessionFileError) -> Int {
            let text = try node.string(attribute)
            let digits = text.hasPrefix("-") ? text.utf8.dropFirst() : text.utf8[...]
            guard !digits.isEmpty, digits.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int(text) else {
                throw invalid(attribute)
            }
            return value
        }
        guard version >= noiseGateSessionVersion else { throw invalid("version") }
        let threshold = try whole("threshold")
        let range = try whole("range")
        guard NoiseGate.thresholds.contains(threshold) else { throw invalid("threshold") }
        guard let value = NoiseGate(threshold: threshold, range: range) else { throw invalid("range") }
        self.init(value, isBypassed: try node.flag("bypassed", since: noiseGateSessionVersion, version: version))
    }
}
