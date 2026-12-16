import Foundation
import Testing

@testable import DirigibleCore

/// The `pan` attribute of a track (decision 0085 D7, criterion C7): a pan saves and reads back, the
/// center writes no attribute and the lower version (0024 P6), each bad value is refused with the
/// attribute, an archived session with a pan takes the pan version, and version 25 reads a pan with
/// the law of D2.
struct SessionPanFileTests {
    let files = SessionFileTests()

    /// `session` with the pan `position` on each track of `tracks`.
    static func with(_ position: Int, _ session: Session, tracks: Set<TrackID>) throws -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].pan = try TrackPan(position)
        }
        return session
    }

    static func written(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// A file of `version` with one mono track "t1" whose `<track>` has `pan="<text>"` after `gain`.
    func file(pan text: String, version: Int = 25) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let saved = Self.written(try session.checkedData())
        let gain = #"gain="0" layout="mono""#
        try #require(saved.contains(gain) && saved.contains(#"version="1""#), "\(saved)")
        let edited = saved.replacingOccurrences(of: #"version="1""#, with: #"version="\#(version)""#)
            .replacingOccurrences(of: gain, with: #"gain="0" pan="\#(text)" layout="mono""#)
        return Data(edited.utf8)
    }

    /// C7: p -30 on the mono "t1" and p 100 on the stereo "t2" save after `gain` and read back
    /// equal, in version 25.
    @Test func aPanSavesAndReadsBack() throws {
        let session = try Self.with(100, try Self.with(-30, try files.fullSession(), tracks: ["t1"]), tracks: ["t2"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.pan == (try TrackPan(-30)))
        #expect(read.track("t2")?.pan == (try TrackPan(100)))
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"gain="0" pan="-30" layout="mono""#), "\(saved)")
        #expect(saved.contains(#"gain="-2.5" pan="100" layout="stereo""#), "\(saved)")
        #expect(panSessionVersion == 25 && saved.contains(#"version="25""#), "\(saved)")
    }

    /// C7 and 0024 P6: the center writes no attribute and the version of the other data, also after
    /// the last pan goes back to the center, with the same bytes as before.
    @Test func theCenterWritesNoAttributeAndTheLowerVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        let before = try session.checkedData()
        #expect(!Self.written(before).contains("pan="), "P6: the center writes no attribute")
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = try Self.with(-1, session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == panSessionVersion, "two tracks with a pan")
        session = try Self.with(0, session, tracks: ["t1"])
        #expect(session.fileVersion == panSessionVersion, "one track keeps its pan")
        #expect(Self.written(try session.checkedData()).components(separatedBy: " pan=").count == 2)
        session = try Self.with(0, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last pan goes back to the center")
    }

    /// C7 and record 0085 D7: each value that is not a whole number from -100 to 100 is refused with
    /// the attribute; the ends of the range read.
    @Test func eachRefusalNamesThePan() throws {
        let refusal = SessionFileError.invalidValue(element: "track", attribute: "pan")
        for bad in ["101", "-101", "1.5", "+5", "abc", "", "-", " 5", "99999999999999999999"] {
            #expect(throws: refusal, "\(bad)") { try Session(xml: try file(pan: bad)) }
        }
        for (text, position) in [("100", 100), ("-100", -100), ("-30", -30), ("0", 0)] {
            #expect(try Session(xml: try file(pan: text)).track("t1")?.pan == (try TrackPan(position)), "\(text)")
        }
    }

    /// C7: a `pan` in a file of version 24 or lower is refused with the attribute.
    @Test func aPanBelowItsVersionIsRefused() throws {
        let refusal = SessionFileError.invalidValue(element: "track", attribute: "pan")
        for version in [1, 11, 24] {
            #expect(throws: refusal, "version \(version)") { try Session(xml: try file(pan: "-30", version: version)) }
        }
        #expect(try Session(xml: try file(pan: "-30")).track("t1")?.pan == (try TrackPan(-30)))
    }

    /// C7 and 0072 State: an archived session with a pan saves version 25 with `archive="flac"` and
    /// reads back equal.
    @Test func anArchivedSessionWithAPanSavesVersion25() throws {
        var plain = try files.fullSession()
        plain.archive = .flac
        let session = try Self.with(30, plain, tracks: ["t2"])
        #expect(session.fileVersion == panSessionVersion, "P7: the archive takes the pan version")

        let data = try session.checkedData()
        let read = try Session(xml: data)

        let saved = Self.written(data)
        #expect(saved.contains(#"version="25""#) && saved.contains(#"archive="flac""#), "\(saved)")
        let equal = read == session
        #expect(equal && read.archive == .flac, "the read session equals the archived session")
    }

    /// C7 and record 0085 D7: the law of D2 defines the pan value of version 25, so a version 25 file
    /// with `pan="-50"` on a mono track reads to the C1 factors.
    @Test func version25ReadsThePanWithTheLawOfTheRecord() throws {
        let track = try #require(try Session(xml: try file(pan: "-50")).track("t1"))
        let (left, right) = track.pan.factors(for: track.layout)
        #expect(abs(left - 1.30656) <= 1e-5, "left \(left)")
        #expect(abs(right - 0.54120) <= 1e-5, "right \(right)")
    }
}
