import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the noise gate of each track whose noise gate is
/// not off (decision 0088 D9, C10).
extension InfoCommandTests {
    /// Track `t1` has -40 dBFS and 6 dB, `t2` a bypassed standard noise gate, and `t3` the noise
    /// gate off.
    static func gated() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setNoiseGate([
            "t1": try TrackNoiseGateCommandTests.gate(-40, 6),
            "t2": try TrackNoiseGateCommandTests.gate(-55, 20, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }

    /// One `gate` line under each track whose noise gate is not off: the threshold and the range,
    /// with `, bypassed` after them for a bypassed noise gate.
    @Test func noiseGateLine() async throws {
        let text = try await Self.gated().run("info", "PKG").stdout

        let expected = [
            #"track t1 "t1" mono 0.0 dB"#, "  gate -40 dBFS, range 6 dB",
            #"track t2 "t2" mono 0.0 dB"#, "  gate -55 dBFS, range 20 dB, bypassed",
            #"track t3 "t3" mono 0.0 dB"#,
        ]
        #expect(text.split(separator: "\n").dropFirst().map(String.init) == expected, "C10: \(text)")
    }

    /// The JSON gives `noiseGate` with `threshold` and `range`, and `bypassed` only when it is true.
    /// `session_info` gives the same object. A track with the noise gate off has no key.
    @Test func noiseGateJSON() async throws {
        let package = try Self.gated()

        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])

        for view in [json, toolResult(answer(answers, id: 1)).text] {
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            let one = NSDictionary(dictionary: tracks[0]["noiseGate"] as? [String: Any] ?? [:])
            let two = NSDictionary(dictionary: tracks[1]["noiseGate"] as? [String: Any] ?? [:])
            #expect(one == ["threshold": -40, "range": 6] as NSDictionary, "C10: \(view)")
            #expect(two == ["threshold": -55, "range": 20, "bypassed": true] as NSDictionary, "C10: \(view)")
            #expect(tracks[2]["noiseGate"] == nil, "C10: \(view)")
        }
    }
}
