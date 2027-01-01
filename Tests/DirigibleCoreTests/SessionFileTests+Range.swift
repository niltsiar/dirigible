import Foundation
import Testing

@testable import DirigibleCore

/// C2: the range of a pending take in `session.xml` (decision 0003), at `rangeSessionVersion`.
extension SessionFileTests {
    /// Take 4 from frame 96 000, over the audio before frame 9 600 000.
    static func rangeTake(_ length: Recording.Range.Length, armed: [TrackID] = ["t1"]) -> Recording {
        Recording(
            take: 4, playheadFrame: 96_000, takeStartHostTimeNanos: 13_018_583_333, armedTracks: armed,
            range: Recording.Range(end: 9_600_000, length: length))
    }

    /// Track "t1" with `rangeTake(length)`.
    static func rangeSession(_ length: Recording.Range.Length) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRecording(rangeTake(length))
        return session
    }

    @Test(arguments: [Recording.Range.Length.fixed, .free])
    func aRangeOfATakeReadsBackEqual(length: Recording.Range.Length) throws {
        let session = try Self.rangeSession(length)

        try session.write(to: package)

        let text = try String(contentsOf: sessionXML, encoding: .utf8)
        #expect(text.contains(#"rangeEnd="9600000" rangeLength="\#(length == .fixed ? "fixed" : "free")""#), "\(text)")
        #expect(try Session(contentsOf: package).recording == Self.rangeTake(length))
    }

    @Test func theBuildBeforeRefusesARange() throws {
        let data = try Self.rangeSession(.fixed).checkedData()
        #expect(throws: SessionFileError.unsupportedVersion(rangeSessionVersion)) {
            try Session(xml: data, newest: rangeSessionVersion - 1)
        }
    }

    /// One damage of the file of `rangeSession(.fixed)`: `new` is in the place of `old`, and the same file with
    /// `valid` there reads.
    struct RangeDamage: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let old: String
        let new: String
        let valid: String
        let error: SessionFileError

        init(_ testDescription: String, _ old: String, _ new: String, valid: String? = nil, _ error: SessionFileError) {
            self.testDescription = testDescription
            (self.old, self.new, self.valid) = (old, new, valid ?? old)
            self.error = error
        }

        static let list = [
            RangeDamage(
                "an end alone", #" rangeLength="fixed""#, "",
                .missingAttribute(element: "recording", attribute: "rangeLength")),
            RangeDamage(
                "a length alone", #" rangeEnd="9600000""#, "",
                .missingAttribute(element: "recording", attribute: "rangeEnd")),
            RangeDamage(
                "an unknown length", #"rangeLength="fixed""#, #"rangeLength="Fixed""#, valid: #"rangeLength="free""#,
                .invalidValue(element: "recording", attribute: "rangeLength")),
            RangeDamage(
                "an end that is no number", #"rangeEnd="9600000""#, #"rangeEnd="1.5""#,
                .invalidValue(element: "recording", attribute: "rangeEnd")),
            RangeDamage(
                "an end at the playhead", #"rangeEnd="9600000""#, #"rangeEnd="96000""#, valid: #"rangeEnd="96001""#,
                .invalidSession(.frameOutOfRange)),
            RangeDamage(
                "an end over the limit", #"rangeEnd="9600000""#, #"rangeEnd="1099511627777""#,
                valid: #"rangeEnd="1099511627776""#, .invalidSession(.frameOutOfRange)),
            RangeDamage(
                "a lower version", #"version="\#(rangeSessionVersion)""#, #"version="\#(rangeSessionVersion - 1)""#,
                .invalidValue(element: "recording", attribute: "rangeEnd")),
        ]
    }

    @Test(arguments: RangeDamage.list) func eachDamagedRangeIsRefused(damage: RangeDamage) throws {
        let text = try Self.rangeSession(.fixed).xmlText()
        try #require(text.components(separatedBy: damage.old).count == 2, "one \(damage.old) in \(text)")
        #expect(throws: damage.error) { try Session(xml: Data(text.replacing(damage.old, with: damage.new).utf8)) }
        #expect(throws: Never.self) { try Session(xml: Data(text.replacing(damage.old, with: damage.valid).utf8)) }
    }
}
