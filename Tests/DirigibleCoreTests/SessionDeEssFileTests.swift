import Foundation
import Testing

@testable import DirigibleCore

/// The `<deess>` element of a track (decision 0086, criterion C9): each field saves and reads back,
/// `off` writes no element (0024 P6), each bad value is refused with its attribute, and the origin
/// `<deess>` of a rendered file (0064 D7) stays apart from the track de-ess.
struct SessionDeEssFileTests {
    let files = SessionFileTests()

    static func deess(_ hertz: Int, _ decibels: Int, bypassed: Bool = false) throws -> TrackDeEss {
        let value: DeEss = try #require(DeEss(hertz: hertz, decibels: decibels))
        return TrackDeEss(value, isBypassed: bypassed)
    }

    /// `session` with `deess` on each track of `tracks`.
    static func with(_ deess: TrackDeEss, _ session: Session, tracks: Set<TrackID>) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].deess = deess
        }
        return session
    }

    static func written(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// The saved text of a session with 6,000 Hz and 10 dB on "t1", with `old` replaced by `new`.
    func edited(_ old: String, _ new: String) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let saved = Self.written(try Self.with(try Self.deess(6_000, 10), session, tracks: ["t1"]).checkedData())
        let edited = saved.replacingOccurrences(of: old, with: new)
        #expect(edited != saved || old == new, "the saved text has no \(old)")
        return Data(edited.utf8)
    }

    /// C9 a: 6,000 Hz and 10 dB on "t1", 7,250 Hz and 40 dB bypassed on "t2", and `off` on "t3" save
    /// and read back equal. Only "t1" and "t2" write an element, and `bypassed` is only on "t2".
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let standard = try Self.deess(6_000, 10)
        let bypassed = try Self.deess(7_250, 40, bypassed: true)
        session = Self.with(standard, Self.with(bypassed, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.deess == standard && read.track("t2")?.deess == bypassed)
        #expect(read.track("t3")?.deess == .off)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"<deess hz="6000" decibels="10">"#), "\(saved)")
        #expect(saved.contains(#"<deess hz="7250" decibels="40" bypassed="true">"#), "\(saved)")
        #expect(saved.components(separatedBy: "<deess ").count == 3, "\(saved)")
        #expect(deessSessionVersion == 26 && saved.contains(#"version="26""#), "\(saved)")
    }

    /// C9 a: `<deess>` follows `<eq>`, else `<match>`, else `<route>`, and comes before `<compressor>`
    /// and the clips.
    @Test func theElementFollowsTheEQAndPrecedesTheCompressor() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Guest app", layout: .mono)
        try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t3")
        let match = try VoiceMatchTests.match(VoiceMatchTests.flat)
        try session.setMatch(["t1": match, "t2": match])
        session = SessionEQFileTests.with(try SessionEQFileTests.example(), session, tracks: ["t1"])
        let compressor = try SessionCompressorFileTests.compressor(40)
        session = SessionCompressorFileTests.with(compressor, session, tracks: ["t1", "t2", "t3"])
        session = Self.with(try Self.deess(5_000, 12), session, tracks: ["t1", "t2", "t3"])

        let saved = Self.written(try session.checkedData())

        let deesses = saved.ranges(of: "<deess ").map(\.lowerBound)
        try #require(deesses.count == 3, "\(saved)")
        let compressors = saved.ranges(of: "<compressor ").map(\.lowerBound)
        try #require(compressors.count == 3, "\(saved)")
        let matches = saved.ranges(of: "<match ").map(\.lowerBound)
        try #require(matches.count == 2, "\(saved)")
        func at(_ part: String) -> String.Index { saved.range(of: part)?.lowerBound ?? saved.endIndex }
        let order = [
            at(#"<route device="usb-1""#), matches[0], at("<eq "), deesses[0], compressors[0], at(#"<clip id="c1""#),
            at(#"<route device="usb-2""#), matches[1], deesses[1], compressors[1], at(#"<clip id="c3""#),
            at(#"<route app="us.zoom.xos""#), deesses[2], compressors[2],
        ]
        #expect(order == order.sorted(), "\(saved)")
        #expect(try Session(xml: Data(saved.utf8)) == session)
    }

    /// C9 a and 0024 P6: `off` writes no element and the version of the other data, also after the
    /// last de-ess goes off, with the same bytes as before.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackDeEss(nil, isBypassed: true), session, tracks: ["t2"])
        let before = try session.checkedData()
        #expect(!Self.written(before).contains("<deess"), "P6: off writes no element, also with a bypass")
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.deess(6_000, 10), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == deessSessionVersion, "two tracks with a de-ess")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == deessSessionVersion, "one track keeps its de-ess")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last de-ess goes off")
    }

    /// C9 a: each bad value of record 0086 is refused with its attribute, and its near value reads.
    @Test func eachRefusalNamesItsAttribute() throws {
        let invalid = { (attribute: String) in SessionFileError.invalidValue(element: "deess", attribute: attribute) }
        let value = #"hz="6000" decibels="10""#
        let hz = { (text: String) in #"hz="\#(text)" decibels="10""# }
        let decibels = { (text: String) in #"hz="6000" decibels="\#(text)""# }
        let cases: [(bad: String, good: String, error: SessionFileError)] = [
            (decibels("0"), decibels("1"), invalid("decibels")),
            (decibels("41"), decibels("40"), invalid("decibels")),
            (decibels("10.0"), value, invalid("decibels")),
            (decibels("abc"), value, invalid("decibels")),
            (decibels(""), value, invalid("decibels")),
            (decibels("+10"), value, invalid("decibels")),
            (decibels(" 10"), value, invalid("decibels")),
            (decibels("-1"), value, invalid("decibels")),
            (decibels("99999999999999999999"), decibels("39"), invalid("decibels")),
            (hz("1999"), hz("2000"), invalid("hz")),
            (hz("16001"), hz("16000"), invalid("hz")),
            (hz("6000.0"), value, invalid("hz")),
            (hz("abc"), value, invalid("hz")),
            (hz("+6000"), value, invalid("hz")),
            (hz("6e3"), value, invalid("hz")),
            (#"decibels="10""#, value, SessionFileError.missingAttribute(element: "deess", attribute: "hz")),
            (#"hz="6000""#, value, SessionFileError.missingAttribute(element: "deess", attribute: "decibels")),
            (value + #" bypassed="yes""#, value + #" bypassed="false""#, invalid("bypassed")),
            (value + #" bypassed="TRUE""#, value + #" bypassed="true""#, invalid("bypassed")),
        ]
        for (bad, good, error) in cases {
            #expect(throws: error, "\(bad)") { try Session(xml: try edited(value, bad)) }
            #expect(try Session(xml: try edited(value, good)).track("t1")?.deess != .off, "\(good)")
        }
        let near: [(String, TrackDeEss)] = [
            (decibels("1"), try Self.deess(6_000, 1)), (decibels("40"), try Self.deess(6_000, 40)),
            (hz("2000"), try Self.deess(2_000, 10)), (hz("16000"), try Self.deess(16_000, 10)),
            (hz("06000"), try Self.deess(6_000, 10)),
            (value + #" bypassed="false""#, try Self.deess(6_000, 10)),
            (value + #" bypassed="true""#, try Self.deess(6_000, 10, bypassed: true)),
        ]
        for (text, deess) in near {
            #expect(try Session(xml: try edited(value, text)).track("t1")?.deess == deess, "\(text)")
        }
    }

    /// C9 a: a track `<deess>` in a file of the version before `deessSessionVersion` and two in a track
    /// are refused; the saved file with one `<deess>` reads.
    @Test func aDeEssBelowItsVersionOrTwiceIsRefused() throws {
        let version = #"version="\#(deessSessionVersion)""#
        #expect(throws: SessionFileError.invalidValue(element: "deess", attribute: "version")) {
            try Session(xml: try edited(version, #"version="\#(deessSessionVersion - 1)""#))
        }
        let second = #"</deess><deess hz="9000" decibels="3"></deess>"#
        #expect(throws: SessionFileError.invalidValue(element: "deess", attribute: "count")) {
            try Session(xml: try edited("</deess>", second))
        }
        #expect(try Session(xml: try edited(version, version)).track("t1")?.deess == (try Self.deess(6_000, 10)))
    }

    /// C9 b: a rendered file with an origin `<deess>` reads as before at versions 14 and 25, its track
    /// has `off`, and a save keeps the origin element and the file version. Beside a track de-ess, the
    /// origin keeps its own value.
    @Test func anOriginDeEssStaysApartFromTheTrackDeEss() throws {
        var session = try files.renderedBeforeSource(try files.allRepairs())
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.place(Clip(id: "c", file: "a NR", start: 0, offset: 0, length: 300_000), on: "t")
        let data = try session.checkedData()
        let text = Self.written(data)
        #expect(text.contains(#"version="14""#) && text.contains(#"<deess hz="7250" decibels="17">"#), "\(text)")

        for version in ["14", "25"] {
            let old = text.replacingOccurrences(of: #"version="14""#, with: #"version="\#(version)""#)
            let read = try Session(xml: Data(old.utf8))
            let equal = read == session
            #expect(equal && read.track("t")?.deess == .off, "version \(version)")
            #expect(read.files["a NR"]?.origin?.treatment == (try files.allRepairs()), "version \(version)")
            #expect(try read.checkedData() == data, "version \(version): the save keeps the origin and version 14")
        }

        let deess = try Self.deess(3_000, 5, bypassed: true)
        let tracked = Self.with(deess, session, tracks: ["t"])
        let read = try Session(xml: try tracked.checkedData())
        #expect(read == tracked && read.track("t")?.deess == deess)
        #expect(read.files["a NR"]?.origin?.treatment == (try files.allRepairs()))
    }

    /// C9 a, seeded: random de-ess values, bypasses, and `off` on five tracks save and read back equal,
    /// at `deessSessionVersion` when a track has a de-ess and at the version of the other data else.
    @Test(arguments: [UInt64(20_261_216)]) func randomDeEssesReadBackEqual(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var withAny = 0
        for _ in 0..<40 {
            var session = Session(sampleRate: 48_000)
            for index in 0..<5 {
                let id = TrackID("t\(index)")
                try session.addTrack(id, name: "Track \(index)", layout: .mono)
                guard Bool.random(using: &random) else { continue }
                let deess = try Self.deess(
                    Int.random(in: 2_000...16_000, using: &random), Int.random(in: 1...40, using: &random),
                    bypassed: Bool.random(using: &random))
                session = Self.with(deess, session, tracks: [id])
            }
            let hasDeEss = session.tracks.contains { $0.deess != .off }
            if hasDeEss { withAny += 1 }
            let data = try session.checkedData()
            #expect(try Session(xml: data) == session, "seed \(seed)")
            let version = hasDeEss ? 26 : 1
            #expect(Self.written(data).contains(#"version="\#(version)""#), "seed \(seed)")
        }
        #expect(withAny > 0 && withAny < 40, "the cases hold both forms")
    }
}
