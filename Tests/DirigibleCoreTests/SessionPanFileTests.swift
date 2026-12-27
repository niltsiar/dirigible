import Foundation
import Testing

@testable import DirigibleCore

/// The `pan` attribute of a track (decision 0085 D7, criterion C7): a pan saves and reads back, the
/// center writes no attribute and the lower version (0024 P6), each bad value is refused with the
/// attribute, an archived session with a pan takes the pan version, and version 25 reads a pan with
/// the law of D2.
struct SessionPanFileTests: TrackEffectFile {
    let files = SessionFileTests()

    static var effect: WritableKeyPath<Track, TrackPan> { \.pan }

    /// `session` with the pan `position` on each track of `tracks`.
    static func with(_ position: Int, _ session: Session, tracks: Set<TrackID>) throws -> Session {
        with(try TrackPan(position), session, tracks: tracks)
    }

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
}
