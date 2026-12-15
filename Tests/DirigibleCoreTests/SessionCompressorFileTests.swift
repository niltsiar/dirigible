import Foundation
import Testing

@testable import DirigibleCore

/// The `<compressor>` element of a track (decision 0084 D6, criterion C9): each field saves and reads
/// back, `off` writes no element (0024 P6), each bad value is refused with its attribute, and an
/// archived session with a compressor takes the compressor version.
struct SessionCompressorFileTests {
    let files = SessionFileTests()

    static func compressor(_ amount: Int, bypassed: Bool = false) throws -> TrackCompressor {
        TrackCompressor(amount: try TrackCompressor.Amount(amount), isBypassed: bypassed)
    }

    /// `session` with `compressor` on each track of `tracks`.
    static func with(_ compressor: TrackCompressor, _ session: Session, tracks: Set<TrackID>) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].compressor = compressor
        }
        return session
    }

    static func written(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// The saved text of a session with amount 50 on "t1", with `old` replaced by `new`.
    func edited(_ old: String, _ new: String) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let saved = Self.written(try Self.with(try Self.compressor(50), session, tracks: ["t1"]).checkedData())
        let edited = saved.replacingOccurrences(of: old, with: new)
        #expect(edited != saved || old == new, "the saved text has no \(old)")
        return Data(edited.utf8)
    }

    /// C9: amount 50 on "t1", amount 100 bypassed on "t2", and `off` on "t3" save and read back
    /// equal. Only "t1" and "t2" write an element, and `bypassed` is only on "t2".
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let fifty = try Self.compressor(50)
        let full = try Self.compressor(100, bypassed: true)
        session = Self.with(fifty, Self.with(full, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.compressor == fifty && read.track("t2")?.compressor == full)
        #expect(read.track("t3")?.compressor == .off)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"<compressor amount="50">"#), "\(saved)")
        #expect(saved.contains(#"<compressor amount="100" bypassed="true">"#), "\(saved)")
        #expect(saved.components(separatedBy: "<compressor ").count == 3, "\(saved)")
        #expect(saved.contains(#"version="\#(compressorSessionVersion)""#), "\(saved)")
    }

    /// C9: `<compressor>` follows `<eq>`, else `<match>`, else `<route>`, and comes before the clips.
    @Test func theElementFollowsTheEQElseTheMatchElseTheRoute() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Guest app", layout: .mono)
        try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t3")
        let match = try VoiceMatchTests.match(VoiceMatchTests.flat)
        try session.setMatch(["t1": match, "t2": match])
        session = SessionEQFileTests.with(try SessionEQFileTests.example(), session, tracks: ["t1"])
        session = Self.with(try Self.compressor(40), session, tracks: ["t1", "t2", "t3"])

        let saved = Self.written(try session.checkedData())

        let compressors = saved.ranges(of: "<compressor ").map(\.lowerBound)
        try #require(compressors.count == 3, "\(saved)")
        let matches = saved.ranges(of: "<match ").map(\.lowerBound)
        try #require(matches.count == 2, "\(saved)")
        func at(_ part: String) -> String.Index { saved.range(of: part)?.lowerBound ?? saved.endIndex }
        let order = [
            at(#"<route device="usb-1""#), matches[0], at("<eq "), compressors[0], at(#"<clip id="c1""#),
            at(#"<route device="usb-2""#), matches[1], compressors[1], at(#"<clip id="c3""#),
            at(#"<route app="us.zoom.xos""#), compressors[2],
        ]
        #expect(order == order.sorted(), "\(saved)")
    }

    /// C9 and 0024 P6: `off` writes no element and the version of the other data, also after the
    /// last compressor goes off, with the same bytes as before.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackCompressor(amount: nil, isBypassed: true), session, tracks: ["t2"])
        let document = Self.written(session.xmlDocument().xmlData())
        #expect(!document.contains("<compressor"), "P6: off writes no element, also with a bypass")
        let before = try session.checkedData()
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.compressor(30), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == compressorSessionVersion, "two tracks with a compressor")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == compressorSessionVersion, "one track keeps its compressor")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last compressor goes off")
    }

    /// C9: each bad value of record 0084 D6 is refused with its attribute, and its near value reads.
    @Test func eachRefusalNamesItsAttribute() throws {
        let invalid = { (attribute: String) in
            SessionFileError.invalidValue(element: "compressor", attribute: attribute)
        }
        let amount = #"amount="50""#
        let cases: [(bad: String, good: String, error: SessionFileError)] = [
            (#"amount="0""#, #"amount="1""#, invalid("amount")),
            (#"amount="101""#, #"amount="100""#, invalid("amount")),
            (#"amount="50.0""#, amount, invalid("amount")),
            (#"amount="abc""#, amount, invalid("amount")),
            (#"amount="""#, amount, invalid("amount")),
            (#"amount="+50""#, amount, invalid("amount")),
            (#"amount="-1""#, amount, invalid("amount")),
            (#"amount=" 50""#, amount, invalid("amount")),
            (#"amount="5e1""#, amount, invalid("amount")),
            (#"amount="99999999999999999999""#, #"amount="99""#, invalid("amount")),
            ("", amount, SessionFileError.missingAttribute(element: "compressor", attribute: "amount")),
            (#"amount="50" bypassed="yes""#, #"amount="50" bypassed="false""#, invalid("bypassed")),
            (#"amount="50" bypassed="TRUE""#, #"amount="50" bypassed="true""#, invalid("bypassed")),
        ]
        for (bad, good, error) in cases {
            #expect(throws: error, "\(bad)") { try Session(xml: try edited(amount, bad)) }
            #expect(try Session(xml: try edited(amount, good)).track("t1")?.compressor != .off, "\(good)")
        }
        for (text, value) in [("1", 1), ("100", 100), ("050", 50)] {
            let read = try Session(xml: try edited(amount, #"amount="\#(text)""#))
            #expect(read.track("t1")?.compressor == (try Self.compressor(value)), "\(text)")
        }
        let shown = try Session(xml: try edited(amount, #"amount="50" bypassed="false""#))
        #expect(shown.track("t1")?.compressor == (try Self.compressor(50)))
    }

    /// C9: a `<compressor>` in a file of the version before `compressorSessionVersion` and two in a
    /// track are refused; the saved file with one `<compressor>` reads.
    @Test func aCompressorBelowItsVersionOrTwiceIsRefused() throws {
        let version = #"version="\#(compressorSessionVersion)""#
        #expect(throws: SessionFileError.invalidValue(element: "compressor", attribute: "version")) {
            try Session(xml: try edited(version, #"version="\#(compressorSessionVersion - 1)""#))
        }
        let second = #"</compressor><compressor amount="10"></compressor>"#
        #expect(throws: SessionFileError.invalidValue(element: "compressor", attribute: "count")) {
            try Session(xml: try edited("</compressor>", second))
        }
        #expect(try Session(xml: try edited(version, version)).track("t1")?.compressor == (try Self.compressor(50)))
    }

    /// C9 and 0072 State: an archived session with a compressor saves `compressorSessionVersion` with
    /// `archive="flac"` and reads back equal.
    @Test func anArchivedSessionWithACompressorSavesVersion24() throws {
        var plain = try files.fullSession()
        plain.archive = .flac
        let session = Self.with(try Self.compressor(70, bypassed: true), plain, tracks: ["t2"])
        #expect(session.fileVersion == compressorSessionVersion, "P7: the archive takes the compressor version")

        let data = try session.checkedData()
        let read = try Session(xml: data)

        let saved = Self.written(data)
        #expect(saved.contains(#"version="\#(compressorSessionVersion)""#), "\(saved)")
        #expect(saved.contains(#"archive="flac""#), "\(saved)")
        let equal = read == session
        #expect(equal && read.archive == .flac, "the read session equals the archived session")
    }
}
