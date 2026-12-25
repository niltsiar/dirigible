import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the compressor of each track whose compressor is
/// not off (decision 0084 D7, C10).
extension InfoCommandTests {
    /// Track `t1` has amount 50, `t2` a bypassed amount 100, and `t3` the compressor off.
    static func compressed() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setCompressor([
            "t1": try TrackCompressorCommandTests.compressor(50),
            "t2": try TrackCompressorCommandTests.compressor(100, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }

    /// One `compressor` line under each track whose compressor is not off: the amount, with
    /// `, bypassed` after it for a bypassed compressor.
    @Test func compressorLine() async throws {
        let text = try await Self.compressed().run("info", "PKG").stdout

        let expected = [
            #"track t1 "t1" mono 0.0 dB"#, "  compressor 50",
            #"track t2 "t2" mono 0.0 dB"#, "  compressor 100, bypassed",
            #"track t3 "t3" mono 0.0 dB"#,
        ]
        #expect(text.split(separator: "\n").dropFirst().map(String.init) == expected, "C10: \(text)")
    }

    /// The JSON gives `compressor` with `amount`, and `bypassed` only when it is true.
    /// `session_info` gives the same object. A track with the compressor off has no key.
    @Test func compressorJSON() async throws {
        let package = try Self.compressed()

        for (view, tracks) in try await Self.jsonViews(of: package) {
            let one = NSDictionary(dictionary: tracks[0]["compressor"] as? [String: Any] ?? [:])
            let two = NSDictionary(dictionary: tracks[1]["compressor"] as? [String: Any] ?? [:])
            #expect(one == ["amount": 50] as NSDictionary, "C10: \(view)")
            #expect(two == ["amount": 100, "bypassed": true] as NSDictionary, "C10: \(view)")
            #expect(tracks[2]["compressor"] == nil, "C10: \(view)")
        }
    }

    /// The text of `info --json` and of `session_info`, each with its parsed `tracks`.
    static func jsonViews(of package: TemporaryPackage) async throws -> [(view: String, tracks: [[String: Any]])] {
        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])
        return try [json, toolResult(answer(answers, id: 1)).text].map { view in
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            return (view, tracks)
        }
    }
}
