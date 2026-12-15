import Foundation

extension TrackCompressor {
    /// `<compressor amount>` with an optional `bypassed` (decision 0084 D6), from
    /// `compressorSessionVersion` on. The amount is ASCII digits only, not an `Int` parse: "+50" and
    /// " 50" are refused. The checked init owns the range.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        func invalid(_ attribute: String) -> SessionFileError {
            .invalidValue(element: "compressor", attribute: attribute)
        }
        guard version >= compressorSessionVersion else { throw invalid("version") }
        let text = try node.string("amount")
        guard !text.isEmpty, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int(text),
            let amount = try? Amount(value)
        else { throw invalid("amount") }
        let isBypassed = try node.flag("bypassed", since: compressorSessionVersion, version: version)
        self.init(amount: amount, isBypassed: isBypassed)
    }
}
