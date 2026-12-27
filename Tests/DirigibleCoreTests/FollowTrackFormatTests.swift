import Foundation
import Testing

@testable import DirigibleCore

/// The follow flag of a track (decision 0073): the setter and the `session.xml` attribute
/// `follow="true"` from `followSessionVersion` on.
struct FollowTrackFormatTests {
    let package = TestTemp.root
        .appending(path: "FollowTrackFormatTests-\(UUID().uuidString)/Episode.dirigible")

    func twoTracks() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("host", name: "Host", layout: .mono)
        try session.addTrack("bed", name: "Bed", layout: .stereo)
        return session
    }

    func written(_ session: Session) throws -> String {
        try session.write(to: package)
        return try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
    }

    func file(version: Int, follow: String) -> Data {
        Data(
            document(
                version: "\(version)",
                tracks: #"<track id="bed" name="Bed" gain="0" layout="mono" follow="\#(follow)"/>"#
            ).utf8)
    }

    /// C30: a follow track writes `follow="true"` and the version of the flag, and reads back.
    @Test func aFollowTrackRoundTripsAsVersionV() throws {
        var session = try twoTracks()
        try session.setFollowTrack(true, tracks: ["bed"])

        let xml = try written(session)

        #expect(session.fileVersion == followSessionVersion)
        #expect(xml.contains(#"version="\#(followSessionVersion)""#), "\(xml)")
        #expect(xml.contains(#"<track id="bed" name="Bed" gain="0" layout="stereo" follow="true">"#), "\(xml)")
        #expect(xml.contains(#"<track id="host" name="Host" gain="0" layout="mono">"#), "host has no flag")
        let read = try Session(contentsOf: package)
        #expect(read == session)
        #expect(read.tracks.map(\.isFollowTrack) == [false, true])
    }

    /// C30 (0024 P6): with the flag off again the version is the one of the other data, and no
    /// `follow` text is written.
    @Test func aSessionWithNoFollowTrackKeepsItsVersion() throws {
        var session = try twoTracks()
        try session.setRole(.music, tracks: ["bed"])
        try session.setFollowTrack(true, tracks: ["bed", "host"])
        #expect(session.fileVersion == followSessionVersion)

        try session.setFollowTrack(false, tracks: ["bed", "host"])

        let xml = try written(session)
        #expect(session.fileVersion == 11, "a role and no follow track gives version 11")
        #expect(xml.contains(#"version="11""#) && !xml.contains("follow"), "\(xml)")
    }
}
