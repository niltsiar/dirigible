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
    @Test(.tags(.goodTest)) func aBypassOnAnOffTrackKeepsOffAndTheVersion() async throws {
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

    /// The help, the tool, and the skill give the place of the compressor in the live chain: match, EQ,
    /// de-ess, then the noise gate and the compressor as one gain (decision 0088 D5).
    @Test func eachTextGivesThePlaceOfTheCompressor() async throws {
        let help = try await dirigible("track", "compressor", "--help").stdout
        let tool = try #require(Tool.all.first { $0.name == "track_compressor" })
        for text in [help, tool.description, AgentManual.compressorLine] {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            #expect(line.contains("after the voice match, the EQ, and the de-ess"), "\(line)")
            #expect(line.contains("as one gain with the noise gate"), "\(line)")
        }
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
        try await expectToolMatchesCommand("compressor", cli: cli, tool: tool, steps: steps)
        let before = try tool.xml()
        let refused = try await callTool("track_compressor", ["amount": "101", "tracks": ["t1"]], on: tool)
        #expect(refused.isError && refused.text.hasPrefix("An amount is"), "\(refused)")
        #expect(try tool.xml() == before)
    }
}
