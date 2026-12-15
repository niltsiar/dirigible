import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible track compressor` and the `track_compressor` tool on the files (decision 0084 D7, C10).
/// The package has the mono tracks `t1` and `t2` with no clip, each with the compressor off.
struct TrackCompressorCommandTests {
    static func package() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        return try TemporaryPackage(session)
    }

    static func compressor(_ amount: Int, bypassed: Bool = false) throws -> TrackCompressor {
        TrackCompressor(amount: try TrackCompressor.Amount(amount), isBypassed: bypassed)
    }

    func call(_ package: TemporaryPackage, _ arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        let answers = try await mcp(
            [toolCall(1, "track_compressor", arguments.merging(["package": package.path]) { $1 })])
        return toolResult(answer(answers, id: 1))
    }

    /// Each option sets its own value, and an option that is not given keeps its value. `--amount
    /// off` removes the compressor, so the track writes no `<compressor>` element. `t2` stays off.
    @Test func eachOptionSetsItsValueAndKeepsTheOthers() async throws {
        let package = try Self.package()
        let steps: [(options: [String], expected: TrackCompressor, line: String)] = [
            (["--amount", "50"], try Self.compressor(50), "t1: compressor 50"),
            (["--bypass"], try Self.compressor(50, bypassed: true), "t1: compressor 50, bypassed"),
            (["--amount", "100"], try Self.compressor(100, bypassed: true), "t1: compressor 100, bypassed"),
            (["--no-bypass"], try Self.compressor(100), "t1: compressor 100"),
            (["--amount", "off"], .off, "t1: compressor off"),
        ]
        for (options, expected, line) in steps {
            let run = try await package.run(["track", "compressor", "PKG", "t1"] + options)
            let session = try package.read()

            #expect(run.status == 0 && run.stdout == line + "\n", "C10: \(options): \(run)")
            #expect(session.track("t1")?.compressor == expected, "C10: \(options) sets its value and keeps the others")
            #expect(session.track("t2")?.compressor == .off, "C10: \(options) changes only the named track")
        }
        #expect(!String(decoding: try package.xml(), as: UTF8.self).contains("<compressor"))
    }

    /// A bypass on a track with the compressor off, also after `--amount off`, keeps it off: the
    /// track writes no `<compressor>` element, and session.xml keeps its version (decision 0084 D1
    /// and D6). Near input: `--amount 50` writes the element.
    @Test func aBypassOnAnOffTrackKeepsOffAndTheVersion() async throws {
        let package = try Self.package()
        let version = #"version="\#(try package.read().fileVersion)""#
        try #require(String(decoding: try package.xml(), as: UTF8.self).contains(version))

        for options in [["--bypass"], ["--amount", "off", "--bypass"]] {
            let run = try await package.run(["track", "compressor", "PKG", "t1"] + options)
            let xml = String(decoding: try package.xml(), as: UTF8.self)

            #expect(run.status == 0 && run.stdout == "t1: compressor off\n", "C10: \(options): \(run)")
            #expect(try package.read().track("t1")?.compressor == .off && !xml.contains("<compressor"), "\(xml)")
            #expect(xml.contains(version), "C10: \(options): session.xml keeps \(version)")
        }
        let on = try await package.run("track", "compressor", "PKG", "t1", "--amount", "50")
        let xml = String(decoding: try package.xml(), as: UTF8.self)
        #expect(on.status == 0 && xml.contains(#"<compressor amount="50">"#) && !xml.contains(version), "\(xml)")
    }

    /// An amount that is not off or a whole number from 1 to 100 exits 64 with the rule and changes
    /// nothing; its near value exits 0 and sets the amount.
    @Test(arguments: [("101", 100), ("0", 1), ("+50", 50), ("50.0", 50), ("on", 75), ("1000", 10)])
    func anAmountOutOfRangeExits64AndItsNearValueExits0(bad: String, near: Int) async throws {
        let package = try Self.package()
        let before = try package.xml()

        let refused = try await package.run("track", "compressor", "PKG", "t1", "--amount", bad)
        let unchanged = try package.xml() == before
        let accepted = try await package.run("track", "compressor", "PKG", "t1", "--amount", "\(near)")
        let compressor = try package.read().track("t1")?.compressor
        let expected = try Self.compressor(near)

        #expect(refused.status == 64 && refused.stderr.contains("An amount is off or a whole number from 1 to 100."))
        #expect(unchanged, "C10: --amount \(bad) changed session.xml")
        #expect(accepted.status == 0 && compressor == expected, "C10: --amount \(near): \(accepted)")
    }

    /// No option, or no track, exits 64 and changes nothing.
    @Test func noOptionOrNoTrackExits64() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let none = try await package.run("track", "compressor", "PKG", "t1")
        let noTrack = try await package.run("track", "compressor", "PKG", "--amount", "50")

        #expect(none.status == 64 && none.stderr.contains("Give an amount or a bypass."), "\(none)")
        #expect(noTrack.status == 64 && noTrack.stderr.contains("Give one or more tracks."), "\(noTrack)")
        #expect(try package.xml() == before)
    }

    /// An unknown track exits 1 with its name, and the known track named with it does not change.
    @Test func anUnknownTrackExits1AndChangesNothing() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let run = try await package.run("track", "compressor", "PKG", "t1", "ghost", "--amount", "50")

        #expect(run.status == 1 && run.stderr.contains("ghost"), "\(run)")
        #expect(try package.xml() == before, "C10: an unknown track leaves session.xml as it was")
    }

    /// The tool gives the lines of the command and the same session for the same values, and the
    /// rule of a bad value as an error.
    @Test func theToolGivesTheLinesAndTheSessionOfTheCommand() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        let steps: [(command: [String], arguments: [String: Any])] = [
            (["--amount", "60", "t1", "t2"], ["amount": "60", "tracks": ["t1", "t2"]]),
            (["--bypass", "t2"], ["bypass": true, "tracks": ["t2"]]),
            (["--amount", "20", "--no-bypass", "t2"], ["amount": "20", "bypass": false, "tracks": ["t2"]]),
            (["--amount", "off", "t1"], ["amount": "off", "tracks": ["t1"]]),
        ]
        for (command, arguments) in steps {
            let run = try await cli.run(["track", "compressor", "PKG"] + command)
            let answer = try await call(tool, arguments)

            try #require(run.status == 0, "\(command): \(run)")
            #expect(answer == (String(run.stdout.dropLast()), false), "\(command): \(answer)")
            #expect(try cli.holdsTheSameSession(as: tool), "\(command): the tool and the command differ")
        }
        let before = try tool.xml()
        let refused = try await call(tool, ["amount": "101", "tracks": ["t1"]])
        #expect(refused.isError && refused.text.hasPrefix("An amount is"), "\(refused)")
        #expect(try tool.xml() == before)
    }

    /// The skill line names each argument of `track_compressor`, so a new argument fails here until
    /// the line names it. The manual has no room for the line under its 6000 characters.
    @Test func theSkillNamesEachCompressorArgument() throws {
        let tool = try #require(Tool.all.first { $0.name == "track_compressor" })
        let missing = tool.params.map(\.key).filter { !AgentManual.compressorLine.contains("`\($0)`") }
        #expect(missing.isEmpty, "the compressor line does not name \(missing)")
        #expect(AgentManual.skill.contains(AgentManual.compressorLine))
        #expect(!AgentManual.manual(pathLine: "x").contains(AgentManual.compressorLine))
    }
}
