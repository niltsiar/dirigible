import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the de-ess of each track whose de-ess is not off
/// (decision 0086, C10 a).
extension InfoCommandTests {
    /// Track `t1` has 10 dB at 6,000 Hz, `t2` a bypassed 40 dB at 2,000 Hz, and `t3` the de-ess off.
    static func deessed() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setDeEss([
            "t1": try TrackDeEssCommandTests.deess(6_000, 10),
            "t2": try TrackDeEssCommandTests.deess(2_000, 40, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }

    /// One `deess` line under each track whose de-ess is not off, with `, bypassed` after it for a
    /// bypassed de-ess.
    @Test func deessLine() async throws {
        let text = try await Self.deessed().run("info", "PKG").stdout

        let expected = [
            #"track t1 "t1" mono 0.0 dB"#, "  deess 10 dB at 6000 Hz",
            #"track t2 "t2" mono 0.0 dB"#, "  deess 40 dB at 2000 Hz, bypassed",
            #"track t3 "t3" mono 0.0 dB"#,
        ]
        #expect(text.split(separator: "\n").dropFirst().map(String.init) == expected, "C10: \(text)")
    }

    /// The JSON gives `deess` with `hz` and `decibels`, and `bypassed` only when it is true.
    /// `session_info` gives the same object. A track with the de-ess off has no key.
    @Test func deessJSON() async throws {
        let package = try Self.deessed()

        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])

        for view in [json, toolResult(answer(answers, id: 1)).text] {
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            let one = NSDictionary(dictionary: tracks[0]["deess"] as? [String: Any] ?? [:])
            let two = NSDictionary(dictionary: tracks[1]["deess"] as? [String: Any] ?? [:])
            #expect(one == ["hz": 6_000, "decibels": 10] as NSDictionary, "C10: \(view)")
            #expect(two == ["hz": 2_000, "decibels": 40, "bypassed": true] as NSDictionary, "C10: \(view)")
            #expect(tracks[2]["deess"] == nil, "C10: \(view)")
        }
    }

    /// Under 4,445 Hz no frequency fits, so the inactive line names the lowest rate, not a limit under
    /// 2,000 Hz that the frequency rule refuses.
    @Test func anInactiveDeEssAtALowRateNamesTheLowestRate() async throws {
        var session = Session(sampleRate: 4_000)
        try session.addTrack("t1", name: "t1", layout: .mono)
        try session.setDeEss(["t1": try TrackDeEssCommandTests.deess(6_000, 10)])
        let package = try TemporaryPackage(session)

        let text = try await package.run("info", "PKG").stdout

        #expect(
            text.contains("  deess 10 dB at 6000 Hz, inactive: the effect needs a session rate of 4445 Hz or more\n"),
            "C11: \(text)")
    }

    /// A de-ess over the limit of the session rate plays nothing, so its line says inactive with the
    /// limit, and the JSON has `inactive`. Near input: a bypassed one at the same frequency, and one
    /// at the limit (9,922 Hz at 22,050 Hz), have no such text and no key.
    @Test func anInactiveDeEssSaysSo() async throws {
        var session = Session(sampleRate: 22_050)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setDeEss([
            "t1": try TrackDeEssCommandTests.deess(16_000, 40),
            "t2": try TrackDeEssCommandTests.deess(16_000, 40, bypassed: true),
            "t3": try TrackDeEssCommandTests.deess(9_922, 40),
        ])
        let package = try TemporaryPackage(session)

        let text = try await package.run("info", "PKG").stdout
        let json = try await package.run("info", "PKG", "--json").stdout
        let answers = try await mcp([toolCall(1, "session_info", ["package": package.path])])

        let lines = text.split(separator: "\n").map(String.init).filter { $0.hasPrefix("  deess") }
        #expect(
            lines == [
                "  deess 40 dB at 16000 Hz, inactive: the session rate takes 9922 Hz at most",
                "  deess 40 dB at 16000 Hz, bypassed", "  deess 40 dB at 9922 Hz",
            ], "C11: \(text)")
        for view in [json, toolResult(answer(answers, id: 1)).text] {
            let tracks = try #require(
                (try JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any])?["tracks"]
                    as? [[String: Any]])
            let inactive = tracks.map { ($0["deess"] as? [String: Any])?["inactive"] as? Bool }
            #expect(inactive == [true, nil, nil], "C11: \(view)")
        }
    }
}
