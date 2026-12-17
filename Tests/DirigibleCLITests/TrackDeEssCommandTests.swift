import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible track deess` and the `track_deess` tool on the files (decision 0086, C10 a). The
/// package has the mono tracks `t1` and `t2` with no clip, each with the de-ess off.
struct TrackDeEssCommandTests {
    static func package(rate: Int = 48_000) throws -> TemporaryPackage {
        var session = Session(sampleRate: rate)
        for track in ["t1", "t2"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        return try TemporaryPackage(session)
    }

    static func deess(_ hertz: Int, _ decibels: Int, bypassed: Bool = false) throws -> TrackDeEss {
        let value: DeEss = try #require(DeEss(hertz: hertz, decibels: decibels))
        return TrackDeEss(value, isBypassed: bypassed)
    }

    func call(_ package: TemporaryPackage, _ arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        let answers = try await mcp([toolCall(1, "track_deess", arguments.merging(["package": package.path]) { $1 })])
        return toolResult(answer(answers, id: 1))
    }

    /// Each option sets its own value, and an option that is not given keeps its value. `--hz` on an
    /// off track turns it on at 10 dB, and `--cut off` removes the de-ess, so the track writes no
    /// `<deess>` element. `t2` stays off.
    @Test func eachOptionSetsItsValueAndKeepsTheOthers() async throws {
        let package = try Self.package()
        let steps: [(options: [String], expected: TrackDeEss, line: String)] = [
            (["--hz", "7000"], try Self.deess(7_000, 10), "t1: deess 10 dB at 7000 Hz"),
            (["--cut", "25"], try Self.deess(7_000, 25), "t1: deess 25 dB at 7000 Hz"),
            (["--bypass"], try Self.deess(7_000, 25, bypassed: true), "t1: deess 25 dB at 7000 Hz, bypassed"),
            (["--hz", "2000"], try Self.deess(2_000, 25, bypassed: true), "t1: deess 25 dB at 2000 Hz, bypassed"),
            (["--no-bypass", "--cut", "40"], try Self.deess(2_000, 40), "t1: deess 40 dB at 2000 Hz"),
            (["--cut", "off"], .off, "t1: deess off"),
            (["--cut", "1"], try Self.deess(6_000, 1), "t1: deess 1 dB at 6000 Hz"),
        ]
        for (options, expected, line) in steps {
            let run = try await package.run(["track", "deess", "PKG", "t1"] + options)
            let session = try package.read()

            #expect(run.status == 0 && run.stdout == line + "\n", "C10: \(options): \(run)")
            #expect(session.track("t1")?.deess == expected, "C10: \(options) sets its value and keeps the others")
            #expect(session.track("t2")?.deess == .off, "C10: \(options) changes only the named track")
        }
        _ = try await package.run("track", "deess", "PKG", "t1", "--cut", "off")
        #expect(!String(decoding: try package.xml(), as: UTF8.self).contains("<deess"))
    }

    /// A bypass on a track with the de-ess off, also after `--cut off`, keeps it off: the track writes
    /// no `<deess>` element, and session.xml keeps its version. Near input: `--cut 10` writes the
    /// element and version 26.
    @Test func aBypassOnAnOffTrackKeepsOffAndTheVersion() async throws {
        let package = try Self.package()
        let version = #"version="\#(try package.read().fileVersion)""#
        try #require(String(decoding: try package.xml(), as: UTF8.self).contains(version))

        for options in [["--bypass"], ["--cut", "off", "--bypass"]] {
            let run = try await package.run(["track", "deess", "PKG", "t1"] + options)
            let xml = String(decoding: try package.xml(), as: UTF8.self)

            #expect(run.status == 0 && run.stdout == "t1: deess off\n", "C10: \(options): \(run)")
            #expect(try package.read().track("t1")?.deess == .off && !xml.contains("<deess"), "\(xml)")
            #expect(xml.contains(version), "C10: \(options): session.xml keeps \(version)")
        }
        let on = try await package.run("track", "deess", "PKG", "t1", "--cut", "10")
        let xml = String(decoding: try package.xml(), as: UTF8.self)
        #expect(on.status == 0 && xml.contains(#"<deess hz="6000" decibels="10">"#), "\(xml)")
        #expect(xml.contains(#"version="26""#), "\(xml)")
    }

    /// A value out of range, or text that is not a whole number, exits 64 with the rule and changes
    /// nothing; its near value exits 0 and sets it.
    @Test(arguments: [
        (["--cut", "41"], ["--cut", "40"], "A cut is off or a whole number from 1 to 40."),
        (["--cut", "0"], ["--cut", "1"], "A cut is off or a whole number from 1 to 40."),
        (["--cut", "10.0"], ["--cut", "10"], "A cut is off or a whole number from 1 to 40."),
        (["--cut", "on"], ["--cut", "12"], "A cut is off or a whole number from 1 to 40."),
        (["--hz", "1999"], ["--hz", "2000"], "A frequency is a whole number from 2000 to 16000."),
        (["--hz", "16001"], ["--hz", "16000"], "A frequency is a whole number from 2000 to 16000."),
        (["--hz", "+6000"], ["--hz", "6000"], "A frequency is a whole number from 2000 to 16000."),
    ])
    func aValueOutOfRangeExits64AndItsNearValueExits0(bad: [String], near: [String], rule: String) async throws {
        let package = try Self.package()
        let before = try package.xml()

        let refused = try await package.run(["track", "deess", "PKG", "t1"] + bad)
        let unchanged = try package.xml() == before
        let accepted = try await package.run(["track", "deess", "PKG", "t1"] + near)
        let deess = try package.read().track("t1")?.deess

        #expect(refused.status == 64 && refused.stderr.contains(rule), "C10: \(bad): \(refused)")
        #expect(unchanged, "C10: \(bad) changed session.xml")
        #expect(accepted.status == 0 && deess?.value != nil, "C10: \(near): \(accepted)")
    }

    /// No option, or no track, exits 64 and changes nothing.
    @Test func noOptionOrNoTrackExits64() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let none = try await package.run("track", "deess", "PKG", "t1")
        let noTrack = try await package.run("track", "deess", "PKG", "--cut", "10")

        #expect(none.status == 64 && none.stderr.contains("Give a cut, a frequency, or a bypass."), "\(none)")
        #expect(noTrack.status == 64 && noTrack.stderr.contains("Give one or more tracks."), "\(noTrack)")
        #expect(try package.xml() == before)
    }

    /// An unknown track exits 1 with its name, and the known track named with it does not change.
    @Test func anUnknownTrackExits1AndChangesNothing() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let run = try await package.run("track", "deess", "PKG", "t1", "ghost", "--cut", "10")

        #expect(run.status == 1 && run.stderr.contains("ghost"), "\(run)")
        #expect(try package.xml() == before, "C10: an unknown track leaves session.xml as it was")
    }

    /// A corner at or over 0.45 x the session rate exits 1 with the limit and changes nothing
    /// (decision 0064 D9): 9,923 Hz at 22,050 Hz, and the standard 6,000 Hz of `--cut` on an off
    /// track at 12,000 Hz (limit 5,399 Hz). Near input: 9,922 Hz at 22,050 Hz exits 0.
    @Test func aCornerOverTheSessionLimitExits1() async throws {
        let (slow, slower) = (try Self.package(rate: 22_050), try Self.package(rate: 12_000))
        let before = (try slow.xml(), try slower.xml())

        let over = try await slow.run("track", "deess", "PKG", "t1", "--hz", "9923")
        let standard = try await slower.run("track", "deess", "PKG", "t1", "--cut", "10")
        let after = (try slow.xml(), try slower.xml())
        let near = try await slow.run("track", "deess", "PKG", "t1", "--hz", "9922")

        #expect(over.status == 1 && over.stderr.contains("9923 Hz") && over.stderr.contains("9922 Hz"), "\(over)")
        #expect(standard.status == 1 && standard.stderr.contains("5399 Hz"), "\(standard)")
        #expect(after == before, "C10: a refused corner changed session.xml")
        #expect(near.status == 0 && near.stdout == "t1: deess 10 dB at 9922 Hz\n", "C10: 9922 Hz: \(near)")
    }

    /// Under 4,445 Hz the session rate takes no de-ess frequency, so the refusal names the lowest
    /// rate that does, not a limit under 2,000 Hz that the rule refuses. Near input: 4,445 Hz names
    /// its limit of 2,000 Hz, and takes `--hz 2000`.
    @Test func aRateThatTakesNoFrequencyNamesTheLowestRate() async throws {
        let (none, edge) = (try Self.package(rate: 4_444), try Self.package(rate: 4_445))
        let before = try none.xml()

        let refused = try await none.run("track", "deess", "PKG", "t1", "--cut", "10")
        let limit = try await edge.run("track", "deess", "PKG", "t1", "--cut", "10")
        let taken = try await edge.run("track", "deess", "PKG", "t1", "--hz", "2000")

        #expect(refused.status == 1 && refused.stderr.contains("4445 Hz"), "C10: \(refused)")
        #expect(!refused.stderr.contains("1999 Hz"), "C10: a limit that the rule refuses: \(refused.stderr)")
        #expect(try none.xml() == before, "C10: a refused corner changed session.xml")
        #expect(limit.status == 1 && limit.stderr.contains("2000 Hz at most"), "C10: \(limit)")
        #expect(taken.status == 0 && taken.stdout == "t1: deess 10 dB at 2000 Hz\n", "C10: \(taken)")
    }

    /// `--cut off` removes the de-ess, so it takes no `--hz`: exit 64 with a rule, in the command and
    /// the tool, and no change. Near input: `--cut off` alone, and `--hz` with a cut, exit 0.
    @Test func aFrequencyWithCutOffIsRefused() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        let before = try cli.xml()

        let run = try await cli.run("track", "deess", "PKG", "t1", "--cut", "off", "--hz", "16000")
        let answer = try await call(tool, ["cut": "off", "hz": 16_000, "tracks": ["t1"]])

        let rule = "A cut of off removes the de-ess, so it takes no frequency."
        #expect(run.status == 64 && run.stderr.contains(rule), "C10: \(run)")
        #expect(answer == (rule, true), "C10: \(answer)")
        #expect(try cli.xml() == before && (try tool.xml()) == before, "C10: a refused call changed session.xml")
        let off = try await cli.run("track", "deess", "PKG", "t1", "--cut", "off")
        let with = try await cli.run("track", "deess", "PKG", "t1", "--cut", "5", "--hz", "7000")
        #expect(off.status == 0 && with.status == 0, "\(off) \(with)")
    }

    /// A value that starts with a hyphen is the value of its option, so the rule of the option answers:
    /// `--cut -1` the cut rule, `--hz -1` the frequency rule, both exit 64 with no change.
    @Test func aNegativeValueGetsTheRuleOfItsOption() async throws {
        let package = try Self.package()
        let before = try package.xml()
        let cases = [
            (["--cut", "-1"], "A cut is off or a whole number from 1 to 40."), (["--hz", "-1"], DeEssWork.hertzRule),
        ]

        for (options, rule) in cases {
            let run = try await package.run(["track", "deess", "PKG", "t1"] + options)

            #expect(run.status == 64 && run.stderr.contains(rule), "C10: \(options): \(run)")
            #expect(!run.stderr.contains("Unknown option"), "C10: \(options): \(run.stderr)")
        }
        #expect(try package.xml() == before)
    }

    /// A stored de-ess over the limit of the session rate is inactive: 16,000 Hz at 22,050 Hz, as
    /// Import Session keeps it. An edit that leaves it playing exits 1 with the frequency and the
    /// limit and changes nothing: `--cut 20`, and `--no-bypass` on a bypassed one. Near input: an
    /// edit that leaves it bypassed or off, or moves it under the limit, exits 0.
    @Test func anEditThatLeavesAnInactiveDeEssExits1() async throws {
        func package(bypassed: Bool) throws -> TemporaryPackage {
            var session = Session(sampleRate: 22_050)
            try session.addTrack("t1", name: "t1", layout: .mono)
            try session.setDeEss(["t1": try Self.deess(16_000, 40, bypassed: bypassed)])
            return try TemporaryPackage(session)
        }
        let refused: [(bypassed: Bool, options: [String])] = [(false, ["--cut", "20"]), (true, ["--no-bypass"])]
        for (bypassed, options) in refused {
            let package = try package(bypassed: bypassed)
            let before = try package.xml()

            let run = try await package.run(["track", "deess", "PKG", "t1"] + options)

            #expect(run.status == 1, "C10: \(options) leaves an inactive de-ess: \(run)")
            #expect(run.stderr.contains("16000 Hz") && run.stderr.contains("9922 Hz"), "\(run.stderr)")
            #expect(try package.xml() == before, "C10: \(options) changed session.xml")
        }
        let accepted: [(bypassed: Bool, options: [String], line: String)] = [
            (false, ["--bypass"], "t1: deess 40 dB at 16000 Hz, bypassed"),
            (true, ["--cut", "20"], "t1: deess 20 dB at 16000 Hz, bypassed"),
            (false, ["--cut", "off"], "t1: deess off"),
            (false, ["--hz", "9922"], "t1: deess 40 dB at 9922 Hz"),
        ]
        for (bypassed, options, line) in accepted {
            let run = try await package(bypassed: bypassed).run(["track", "deess", "PKG", "t1"] + options)
            #expect(run.status == 0 && run.stdout == line + "\n", "C10: \(options): \(run)")
        }
    }

    /// The tool gives the lines and the session of the command for the same values, and the rule of
    /// a bad value as an error.
    @Test func theToolGivesTheLinesAndTheSessionOfTheCommand() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        let steps: [(command: [String], arguments: [String: Any])] = [
            (["--cut", "20", "t1", "t2"], ["cut": "20", "tracks": ["t1", "t2"]]),
            (["--hz", "8000", "--bypass", "t2"], ["hz": 8_000, "bypass": true, "tracks": ["t2"]]),
            (["--cut", "5", "--no-bypass", "t2"], ["cut": "5", "bypass": false, "tracks": ["t2"]]),
            (["--cut", "off", "t1"], ["cut": "off", "tracks": ["t1"]]),
        ]
        for (command, arguments) in steps {
            let run = try await cli.run(["track", "deess", "PKG"] + command)
            let answer = try await call(tool, arguments)

            try #require(run.status == 0, "\(command): \(run)")
            #expect(answer == (String(run.stdout.dropLast()), false), "\(command): \(answer)")
            #expect(try cli.holdsTheSameSession(as: tool), "\(command): the tool and the command differ")
        }
        let before = try tool.xml()
        let refused = try await call(tool, ["cut": "41", "tracks": ["t1"]])
        #expect(refused == ("A cut is off or a whole number from 1 to 40.", true), "\(refused)")
        #expect(try tool.xml() == before)
    }

    /// The skill line names each argument of `track_deess`, so a new argument fails here until the
    /// line names it. The manual has no room for the line under its 6000 characters.
    @Test func theSkillNamesEachDeEssArgument() throws {
        let tool = try #require(Tool.all.first { $0.name == "track_deess" })
        let missing = tool.params.map(\.key).filter { !AgentManual.deessLine.contains("`\($0)`") }
        #expect(missing.isEmpty, "the de-ess line does not name \(missing)")
        #expect(AgentManual.deessLine.contains("dirigible track deess"))
        #expect(AgentManual.skill.contains(AgentManual.deessLine))
        #expect(!AgentManual.manual(pathLine: "x").contains(AgentManual.deessLine))
    }
}
