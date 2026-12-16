import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the pan of each track (decision 0085 D8, C8).
extension InfoCommandTests {
    /// Track `t1` is at -30, `t2` at 100, and `t3` at the center.
    static func panned() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setPan(try TrackPan(-30), track: "t1")
        try session.setPan(try TrackPan(100), track: "t2")
        return try TemporaryPackage(session)
    }

    /// One `pan` line under each track that is not at the center: the side, then the distance.
    @Test func panLine() async throws {
        let text = try await Self.panned().run("info", "PKG").stdout

        let expected = [
            #"track t1 "t1" mono 0.0 dB"#, "  pan L 30",
            #"track t2 "t2" mono 0.0 dB"#, "  pan R 100",
            #"track t3 "t3" mono 0.0 dB"#,
        ]
        #expect(text.split(separator: "\n").dropFirst().map(String.init) == expected, "C8: \(text)")
    }

    /// The JSON gives `pan` as an integer on each track, 0 at the center. `session_info` gives the same.
    @Test func panJSON() async throws {
        let package = try Self.panned()

        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])

        for view in [json, toolResult(answer(answers, id: 1)).text] {
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            #expect(tracks.map { $0["pan"] as? Int } == [-30, 100, 0], "C8: \(view)")
        }
    }
}
