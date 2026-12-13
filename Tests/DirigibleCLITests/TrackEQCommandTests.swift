import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible track eq` and the `track_eq` tool on the files (decision 0083 D7, C12). The package has
/// the mono tracks `t1` and `t2` with no clip, each with the flat EQ.
struct TrackEQCommandTests {
    static func package() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        return try TemporaryPackage(session)
    }

    /// An EQ in steps: each band as (Hz, tenths of a dB, hundredths of a Q), with no Q for a shelf.
    /// The defaults are the values of the flat EQ.
    static func eq(
        highPass: Int? = nil, low: (Int, Int, Int?) = (100, 0, nil), mid: (Int, Int, Int) = (1_000, 0, 100),
        high: (Int, Int, Int?) = (8_000, 0, nil), bypassed: Bool = false
    ) throws -> TrackEQ {
        func band(_ value: (Int, Int, Int?)) throws -> TrackEQ.Band {
            let gain = try #require(TrackEQ.Gain(tenths: value.1))
            guard let hundredths = value.2 else { return TrackEQ.Band(hertz: value.0, gain: gain, shape: .shelf) }
            let q = try #require(TrackEQ.Q(hundredths: hundredths))
            return TrackEQ.Band(hertz: value.0, gain: gain, shape: .peak(q))
        }
        let gain = try #require(TrackEQ.Gain(tenths: mid.1))
        let q = try #require(TrackEQ.Q(hundredths: mid.2))
        var pass: TrackEQ.HighPass?
        if let highPass {
            let value = try #require(TrackEQ.HighPass(hertz: highPass))
            pass = value
        }
        return try TrackEQ(
            highPass: pass, low: band(low), mid: TrackEQ.Peak(hertz: mid.0, gain: gain, q: q), high: band(high),
            isBypassed: bypassed)
    }

    func call(_ package: TemporaryPackage, _ arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        let answers = try await mcp([toolCall(1, "track_eq", arguments.merging(["package": package.path]) { $1 })])
        return toolResult(answer(answers, id: 1))
    }

    /// Each option sets its own value, and an option that is not given keeps its value. `t2` stays flat.
    @Test func eachOptionSetsItsValueAndKeepsTheOthers() async throws {
        let package = try Self.package()
        let low = (200, -35, Int?(70))
        let mid = (2_500, 40, 140)
        let high = (9_000, -20, Int?.none)
        let steps: [(options: [String], expected: TrackEQ)] = [
            (["--high-pass", "120"], try Self.eq(highPass: 120)),
            (["--low", "peak:200:-3.5:0.70"], try Self.eq(highPass: 120, low: low)),
            (["--mid", "2500:4:1.4"], try Self.eq(highPass: 120, low: low, mid: mid)),
            (["--high", "shelf:9000:-2.0"], try Self.eq(highPass: 120, low: low, mid: mid, high: high)),
            (["--bypass"], try Self.eq(highPass: 120, low: low, mid: mid, high: high, bypassed: true)),
            (["--high-pass", "off", "--no-bypass"], try Self.eq(low: low, mid: mid, high: high)),
        ]
        var last = CLIResult(status: -1, stdout: "", stderr: "")
        for (options, expected) in steps {
            last = try await package.run(["track", "eq", "PKG", "t1"] + options)
            let session = try package.read()

            try #require(last.status == 0, "\(options): \(last)")
            #expect(session.track("t1")?.eq == expected, "C12: \(options) sets its value and keeps the others")
            #expect(session.track("t2")?.eq == .flat, "C12: \(options) changes only the named track")
        }
        let line =
            "t1: eq high-pass off, low peak 200 Hz -3.5 dB Q 0.70, mid 2500 Hz +4.0 dB Q 1.40, "
            + "high shelf 9000 Hz -2.0 dB"
        #expect(last.stdout == line + "\n", "\(last)")
        let bypassed = try await package.run("track", "eq", "PKG", "t1", "--bypass")
        #expect(bypassed.stdout == line + ", bypassed\n", "\(bypassed)")
    }

    /// `--preset` applies before the other options, wherever it stands on the command line: the old
    /// high-pass and bypass go, and `--mid` replaces the mid band of the preset.
    @Test func aPresetAppliesBeforeTheOtherOptions() async throws {
        let package = try Self.package()
        let old = try Self.eq(highPass: 200, mid: (1_000, 60, 100), bypassed: true)
        try package.edit { session in try session.setEQ(["t1": old]) }

        let run = try await package.run("track", "eq", "PKG", "t1", "--mid", "2000:-3:2", "--preset", "voice")
        let eq = try package.read().track("t1")?.eq

        try #require(run.status == 0, "\(run)")
        let voice = try Self.eq(highPass: 80, low: (200, -20, nil), mid: (2_000, -30, 200), high: (10_000, 20, nil))
        #expect(eq == voice, "C12: the preset applies first, then --mid")
    }

    /// `--preset flat` removes the EQ: the track writes no `<eq>` element. The other track keeps its EQ.
    @Test func presetFlatRemovesTheEQ() async throws {
        let package = try Self.package()
        let phone = try Self.eq(highPass: 300, mid: (1_500, 40, 70), high: (3_400, -120, nil))
        try package.edit { session in try session.setEQ(["t1": try Self.eq(highPass: 80), "t2": phone]) }

        let run = try await package.run("track", "eq", "PKG", "t1", "--preset", "flat")
        let session = try package.read()
        let xml = String(decoding: try package.xml(), as: UTF8.self)

        #expect(run.status == 0 && run.stdout == "t1: eq flat\n", "\(run)")
        #expect(session.track("t1")?.eq == .flat && session.track("t2")?.eq == phone)
        #expect(xml.components(separatedBy: "<eq ").count == 2, "only t2 writes an EQ: \(xml)")
    }

    /// A bypass on a flat track, also after `--preset flat`, keeps the flat EQ: the track writes no
    /// `<eq>` element, and session.xml keeps its version (decision 0083 D1 and D6).
    @Test func aBypassOnAFlatTrackKeepsTheFlatEQ() async throws {
        let package = try Self.package()
        let version = #"version="\#(try package.read().fileVersion)""#
        try #require(String(decoding: try package.xml(), as: UTF8.self).contains(version))

        for options in [["--bypass"], ["--preset", "flat", "--bypass"]] {
            let run = try await package.run(["track", "eq", "PKG", "t1"] + options)
            let xml = String(decoding: try package.xml(), as: UTF8.self)

            #expect(run.status == 0 && run.stdout == "t1: eq flat\n", "\(options): \(run)")
            #expect(try package.read().track("t1")?.eq == .flat && !xml.contains("<eq "), "\(options): \(xml)")
            #expect(xml.contains(version), "\(options): session.xml keeps \(version)")
        }
    }

    /// A value that does not parse or is out of range exits 64 with the rule of its option and
    /// changes nothing; its near value exits 0 and sets the EQ.
    @Test(arguments: [
        ("--high-pass", "39", "40", "A high-pass is"),
        ("--high-pass", "80.5", "400", "A high-pass is"),
        ("--low", "peak:200:3:0.81", "peak:200:3:0.80", "A low band is"),
        ("--low", "shelf:200:3:1", "shelf:200:3", "A low band is"),
        ("--low", "bell:200:3", "shelf:60:-12", "A low band is"),
        ("--mid", "3000:12.5:1", "3000:12:1", "A mid band is"),
        ("--mid", "3000:2.05:1", "3000:2.0:1", "A mid band is"),
        ("--mid", "249:2:1", "250:2:1", "A mid band is"),
        ("--mid", "3000:2:3.001", "3000:2:3.00", "A mid band is"),
        ("--high", "peak:9000:3", "peak:9000:3:0.5", "A high band is"),
        ("--high", "shelf:16001:3", "shelf:16000:+12.0", "A high band is"),
    ])
    func aValueOutOfRangeExits64AndItsNearValueExits0(option: String, bad: String, near: String, rule: String)
        async throws
    {
        let package = try Self.package()
        let before = try package.xml()

        let refused = try await package.run("track", "eq", "PKG", "t1", option, bad)
        let unchanged = try package.xml() == before
        let accepted = try await package.run("track", "eq", "PKG", "t1", option, near)
        let eq = try package.read().track("t1")?.eq

        #expect(refused.status == 64 && refused.stderr.contains(rule), "C12: \(option) \(bad): \(refused)")
        #expect(unchanged, "C12: \(option) \(bad) changed session.xml")
        #expect(accepted.status == 0 && eq != .flat, "C12: \(option) \(near): \(accepted)")
    }

    /// No option, or no track, exits 64 and changes nothing.
    @Test func noOptionOrNoTrackExits64() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let none = try await package.run("track", "eq", "PKG", "t1")
        let noTrack = try await package.run("track", "eq", "PKG", "--mid", "3000:2:1")

        #expect(
            none.status == 64 && none.stderr.contains("Give a preset, a high-pass, a band, or a bypass."), "\(none)")
        #expect(noTrack.status == 64 && noTrack.stderr.contains("Give one or more tracks."), "\(noTrack)")
        #expect(try package.xml() == before)
    }

    /// An unknown track exits 1 with its name, and the known track named with it does not change.
    @Test func anUnknownTrackExits1AndChangesNothing() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let run = try await package.run("track", "eq", "PKG", "t1", "ghost", "--preset", "voice")

        #expect(run.status == 1 && run.stderr.contains("ghost"), "\(run)")
        #expect(try package.xml() == before, "C12: an unknown track leaves session.xml as it was")
    }

    /// The tool gives the lines of the command and the same session for the same values, and the
    /// rule of a bad value as an error.
    @Test func theToolGivesTheLinesAndTheSessionOfTheCommand() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        let steps: [(command: [String], arguments: [String: Any])] = [
            (
                ["--preset", "voice", "--mid", "2000:-3:2", "t1", "t2"],
                ["preset": "voice", "mid": "2000:-3:2", "tracks": ["t1", "t2"]]
            ),
            (
                ["--high-pass", "off", "--low", "peak:150:4.5:0.8", "--bypass", "t2"],
                ["high_pass": "off", "low": "peak:150:4.5:0.8", "bypass": true, "tracks": ["t2"]]
            ),
            (
                ["--high", "peak:12000:-6:2.5", "--no-bypass", "t2"],
                ["high": "peak:12000:-6:2.5", "bypass": false, "tracks": ["t2"]]
            ),
            (["--preset", "flat", "t1"], ["preset": "flat", "tracks": ["t1"]]),
        ]
        for (command, arguments) in steps {
            let run = try await cli.run(["track", "eq", "PKG"] + command)
            let answer = try await call(tool, arguments)

            try #require(run.status == 0, "\(command): \(run)")
            #expect(answer == (String(run.stdout.dropLast()), false), "\(command): \(answer)")
            #expect(try cli.holdsTheSameSession(as: tool), "\(command): the tool and the command differ")
        }
        let before = try tool.xml()
        let refused = try await call(tool, ["mid": "3000:12.5:1", "tracks": ["t1"]])
        #expect(refused.isError && refused.text.hasPrefix("A mid band is"), "\(refused)")
        #expect(try tool.xml() == before)
    }

    /// The skill line names each argument of `track_eq`, so a new argument fails here until the line
    /// names it. The manual has no room for the line under its 6000 characters.
    @Test func theSkillNamesEachEQArgument() throws {
        let tool = try #require(Tool.all.first { $0.name == "track_eq" })
        let missing = tool.params.map(\.key).filter { !AgentManual.eqLine.contains("`\($0)`") }
        #expect(missing.isEmpty, "the EQ line does not name \(missing)")
        #expect(AgentManual.skill.contains(AgentManual.eqLine))
        #expect(!AgentManual.manual(pathLine: "x").contains(AgentManual.eqLine))
    }
}
