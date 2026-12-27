import Foundation
import Testing

@testable import DirigibleCore

/// The `<match>` element of a track at `matchSessionVersion` (decision 0074 D4, C5).
extension SessionFileTests {
    /// A `<match>` with 25 curve values of `gain` at band 0 and 0 elsewhere, and 25 target powers of
    /// `power` at band 0 and 1 elsewhere. A nil attribute is not written.
    static func matchElement(
        amount: String? = "75", bypassed: String? = nil, reference: String? = "Host 01", gain: String = "6.5",
        power: String = "0.25", curveCount: Int = 25, separator: String = " "
    ) -> String {
        let curve = ([gain] + Array(repeating: "0.0", count: curveCount - 1)).joined(separator: separator)
        let target = ([power] + Array(repeating: "1.0", count: 24)).joined(separator: " ")
        let attributes = [
            amount.map { #"amount="\#($0)""# }, reference.map { #"reference="\#($0)""# }, #"curve="\#(curve)""#,
            #"target="\#(target)""#, bypassed.map { #"bypassed="\#($0)""# },
        ]
        return "<match " + attributes.compactMap { $0 }.joined(separator: " ") + "/>"
    }

    func readMatch(_ match: String, version: Int = matchSessionVersion) throws(SessionFileError) -> Session {
        let track = #"<track id="t1" name="Host" gain="0" layout="mono">\#(match)</track>"#
        return try Session(xml: Data(document(version: String(version), tracks: track).utf8))
    }

    /// C5: each bad value is refused with its attribute, and the near value reads.
    @Test func refusals() throws {
        let invalid = { (attribute: String) in SessionFileError.invalidValue(element: "match", attribute: attribute) }
        let cases: [(bad: String, error: SessionFileError, good: String)] = [
            (Self.matchElement(curveCount: 24), invalid("curve"), Self.matchElement(curveCount: 25)),
            (Self.matchElement(separator: "  "), invalid("curve"), Self.matchElement(separator: " ")),
            (Self.matchElement(gain: "12.01"), invalid("curve"), Self.matchElement(gain: "12.0")),
            (Self.matchElement(gain: "-12.01"), invalid("curve"), Self.matchElement(gain: "-12")),
            (Self.matchElement(gain: "nan"), invalid("curve"), Self.matchElement(gain: "1e-3")),
            (Self.matchElement(power: "-1"), invalid("target"), Self.matchElement(power: "0")),
            (Self.matchElement(power: "nan"), invalid("target"), Self.matchElement(power: "0.0")),
            (Self.matchElement(power: "inf"), invalid("target"), Self.matchElement(power: "1e300")),
            (Self.matchElement(amount: "0"), invalid("amount"), Self.matchElement(amount: "1")),
            (Self.matchElement(amount: "101"), invalid("amount"), Self.matchElement(amount: "100")),
            (Self.matchElement(amount: "75.0"), invalid("amount"), Self.matchElement(amount: "75")),
            (Self.matchElement(bypassed: "1"), invalid("bypassed"), Self.matchElement(bypassed: "true")),
            (
                Self.matchElement(reference: nil), .missingAttribute(element: "match", attribute: "reference"),
                Self.matchElement(reference: "Host 01")
            ),
            (
                Self.matchElement(amount: nil), .missingAttribute(element: "match", attribute: "amount"),
                Self.matchElement()
            ),
            (Self.matchElement() + Self.matchElement(), invalid("count"), Self.matchElement()),
        ]
        for (bad, error, good) in cases {
            #expect(throws: error, "\(bad)") { try readMatch(bad) }
            #expect(try readMatch(good).track("t1")?.match != nil, "\(good)")
        }
        #expect(throws: invalid("version"), "a match in a file of the version before") {
            try readMatch(Self.matchElement(), version: matchSessionVersion - 1)
        }
        let read = try #require(
            try readMatch(Self.matchElement(bypassed: "true", gain: "12.0", power: "0")).track("t1")?.match)
        #expect(read.isBypassed && read.curve.decibels[0] == 12 && read.targetPowers[0] == 0)
        #expect(read.amount.percent == 75 && read.reference == "Host 01")
    }
}
