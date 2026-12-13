import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the EQ of each track whose EQ is not flat (decision
/// 0083 D7, C12).
extension InfoCommandTests {
    /// Track `t1` has the Voice values, `t2` a bypassed EQ with no high-pass and a peak in each outer
    /// band, `t3` the flat EQ.
    static func equalized() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        let voice = try TrackEQCommandTests.eq(
            highPass: 80, low: (200, -20, nil), mid: (3_000, 20, 100), high: (10_000, 20, nil))
        let peaks = try TrackEQCommandTests.eq(
            low: (60, 120, 50), mid: (8_000, -120, 300), high: (16_000, 5, 75), bypassed: true)
        try session.setEQ(["t1": voice, "t2": peaks])
        return try TemporaryPackage(session)
    }

    /// One `eq` line under each track whose EQ is not flat: the high-pass, then each band with its
    /// shape, Hz, gain, and the Q of a peak, and `, bypassed` after it for a bypassed EQ.
    @Test func eqLine() async throws {
        let text = try await Self.equalized().run("info", "PKG").stdout

        let expected = [
            #"track t1 "t1" mono 0.0 dB"#,
            "  eq high-pass 80 Hz, low shelf 200 Hz -2.0 dB, mid 3000 Hz +2.0 dB Q 1.00, high shelf 10000 Hz +2.0 dB",
            #"track t2 "t2" mono 0.0 dB"#,
            "  eq high-pass off, low peak 60 Hz +12.0 dB Q 0.50, mid 8000 Hz -12.0 dB Q 3.00, "
                + "high peak 16000 Hz +0.5 dB Q 0.75, bypassed",
            #"track t3 "t3" mono 0.0 dB"#,
        ]
        #expect(text.split(separator: "\n").dropFirst().map(String.init) == expected, "\(text)")
    }

    /// The JSON gives `eq` with `highPass` (left out when off), each band, and `bypassed` only when
    /// it is true. `session_info` gives the same object. A track with the flat EQ has no key.
    @Test func eqJSON() async throws {
        let package = try Self.equalized()

        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])

        for view in [json, toolResult(answer(answers, id: 1)).text] {
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            let one = try #require(tracks[0]["eq"] as? [String: Any], "\(view)")
            let two = try #require(tracks[1]["eq"] as? [String: Any], "\(view)")
            func band(_ eq: [String: Any], _ key: String) -> NSDictionary {
                NSDictionary(dictionary: eq[key] as? [String: Any] ?? [:])
            }
            #expect(one["highPass"] as? Int == 80 && one["bypassed"] == nil, "\(view)")
            #expect(band(one, "low") == ["shape": "shelf", "hertz": 200, "gain": -2.0] as NSDictionary)
            #expect(band(one, "mid") == ["shape": "peak", "hertz": 3_000, "gain": 2.0, "q": 1.0] as NSDictionary)
            #expect(band(one, "high") == ["shape": "shelf", "hertz": 10_000, "gain": 2.0] as NSDictionary)
            #expect(two["highPass"] == nil && two["bypassed"] as? Bool == true, "\(view)")
            #expect(band(two, "low") == ["shape": "peak", "hertz": 60, "gain": 12.0, "q": 0.5] as NSDictionary)
            #expect(band(two, "high") == ["shape": "peak", "hertz": 16_000, "gain": 0.5, "q": 0.75] as NSDictionary)
            #expect(tracks[2]["eq"] == nil, "\(view)")
        }
    }
}
