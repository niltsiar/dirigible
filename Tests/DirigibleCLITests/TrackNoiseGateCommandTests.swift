import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible track gate` and the `track_gate` tool on the files (decision 0088 D9, C10). The
/// package has the mono tracks `t1` and `t2` with no clip, each with the noise gate off.
struct TrackNoiseGateCommandTests {
    static func package() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        return try TemporaryPackage(session)
    }

    static func gate(_ threshold: Int, _ range: Int, bypassed: Bool = false) throws -> TrackNoiseGate {
        let value: NoiseGate = try #require(NoiseGate(threshold: threshold, range: range))
        return TrackNoiseGate(value, isBypassed: bypassed)
    }

    /// Each option sets its own value, and an option that is not given keeps its value.
    /// `--threshold off` removes the noise gate, and `--range` on an off track turns it on at
    /// -55 dBFS. `t2` stays off.
    @Test func eachOptionSetsItsValueAndKeepsTheOthers() async throws {
        let package = try Self.package()
        let steps: [(options: [String], expected: TrackNoiseGate, line: String)] = [
            (["--threshold", "-40"], try Self.gate(-40, 20), "t1: gate -40 dBFS, range 20 dB"),
            (["--range", "6"], try Self.gate(-40, 6), "t1: gate -40 dBFS, range 6 dB"),
            (["--bypass"], try Self.gate(-40, 6, bypassed: true), "t1: gate -40 dBFS, range 6 dB, bypassed"),
            (["--threshold", "-60"], try Self.gate(-60, 6, bypassed: true), "t1: gate -60 dBFS, range 6 dB, bypassed"),
            (["--no-bypass"], try Self.gate(-60, 6), "t1: gate -60 dBFS, range 6 dB"),
            (["--threshold", "off"], .off, "t1: gate off"),
            (["--range", "10"], try Self.gate(-55, 10), "t1: gate -55 dBFS, range 10 dB"),
            (["--threshold", "off", "--bypass"], .off, "t1: gate off"),
        ]
        for (options, expected, line) in steps {
            let run = try await package.run(["track", "gate", "PKG", "t1"] + options)
            let session = try package.read()

            #expect(run.status == 0 && run.stdout == line + "\n", "C10: \(options): \(run)")
            #expect(session.track("t1")?.noiseGate == expected, "C10: \(options) sets its value and keeps the others")
            #expect(session.track("t2")?.noiseGate == .off, "C10: \(options) changes only the named track")
        }
        #expect(!String(decoding: try package.xml(), as: UTF8.self).contains("<noisegate"))
    }

    /// A bypass on a track with the noise gate off, also after `--threshold off`, keeps it off: the
    /// track writes no `<noisegate>` element, and session.xml keeps its version (decision 0088 D1
    /// and D8). Near input: `--threshold -55` writes the element at version 28.
    @Test(.tags(.goodTest)) func aBypassOnAnOffTrackKeepsOffAndTheVersion() async throws {
        let package = try Self.package()
        let version = #"version="\#(try package.read().fileVersion)""#
        try #require(String(decoding: try package.xml(), as: UTF8.self).contains(version))

        for options in [["--bypass"], ["--threshold", "off", "--bypass"]] {
            let run = try await package.run(["track", "gate", "PKG", "t1"] + options)
            let xml = String(decoding: try package.xml(), as: UTF8.self)

            #expect(run.status == 0 && run.stdout == "t1: gate off\n", "C10: \(options): \(run)")
            #expect(try package.read().track("t1")?.noiseGate == .off && !xml.contains("<noisegate"), "\(xml)")
            #expect(xml.contains(version), "C10: \(options): session.xml keeps \(version)")
        }
        let on = try await package.run("track", "gate", "PKG", "t1", "--threshold", "-55")
        let xml = String(decoding: try package.xml(), as: UTF8.self)
        #expect(on.status == 0 && xml.contains(#"<noisegate threshold="-55" range="20">"#), "\(xml)")
        #expect(xml.contains(#"version="28""#), "C10: a noise gate writes version 28: \(xml)")
    }

    /// A threshold that is not off or a whole number from -80 to -20 exits 64 with the rule and
    /// changes nothing; its near value exits 0 and sets the threshold.
    @Test(arguments: [("-81", -80), ("-19", -20), ("+-55", -55), ("-55.0", -55), ("55", -55), ("on", -55)])
    func aThresholdOutOfRangeExits64AndItsNearValueExits0(bad: String, near: Int) async throws {
        let package = try Self.package()
        let before = try package.xml()

        let refused = try await package.run("track", "gate", "PKG", "t1", "--threshold", bad)
        let unchanged = try package.xml() == before
        let accepted = try await package.run("track", "gate", "PKG", "t1", "--threshold", "\(near)")
        let gate = try package.read().track("t1")?.noiseGate
        let expected = try Self.gate(near, 20)

        let rule = "A threshold is off or a whole number from -80 to -20."
        #expect(refused.status == 64 && refused.stderr.contains(rule), "C10: --threshold \(bad): \(refused)")
        #expect(unchanged, "C10: --threshold \(bad) changed session.xml")
        #expect(accepted.status == 0 && gate == expected, "C10: --threshold \(near): \(accepted)")
    }

    /// A range that is not a whole number from 1 to 20 exits 64 with the rule and changes nothing;
    /// its near value exits 0 and sets the range.
    @Test(arguments: [("21", 20), ("0", 1), ("-5", 5), ("+5", 5), ("5.0", 5)])
    func aRangeOutOfRangeExits64AndItsNearValueExits0(bad: String, near: Int) async throws {
        let package = try Self.package()
        let before = try package.xml()

        let refused = try await package.run("track", "gate", "PKG", "t1", "--range", bad)
        let unchanged = try package.xml() == before
        let accepted = try await package.run("track", "gate", "PKG", "t1", "--range", "\(near)")
        let gate = try package.read().track("t1")?.noiseGate
        let expected = try Self.gate(-55, near)

        let rule = "A range is a whole number from 1 to 20."
        #expect(refused.status == 64 && refused.stderr.contains(rule), "C10: --range \(bad): \(refused)")
        #expect(unchanged, "C10: --range \(bad) changed session.xml")
        #expect(accepted.status == 0 && gate == expected, "C10: --range \(near): \(accepted)")
    }

    /// The tool gives the lines of the command and the same session for the same values, and the
    /// rule of a bad value as an error.
    @Test func theToolGivesTheLinesAndTheSessionOfTheCommand() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        let steps: [(command: [String], arguments: [String: Any])] = [
            (["--threshold", "-45", "t1", "t2"], ["threshold": "-45", "tracks": ["t1", "t2"]]),
            (["--range", "12", "--bypass", "t2"], ["range": 12, "bypass": true, "tracks": ["t2"]]),
            (["--no-bypass", "t2"], ["bypass": false, "tracks": ["t2"]]),
            (["--threshold", "off", "t1"], ["threshold": "off", "tracks": ["t1"]]),
        ]
        try await expectToolMatchesCommand("gate", cli: cli, tool: tool, steps: steps)
        let before = try tool.xml()
        let refused = try await callTool("track_gate", ["threshold": "-19", "tracks": ["t1"]], on: tool)
        #expect(refused.isError && refused.text.hasPrefix("A threshold is"), "\(refused)")
        #expect(try tool.xml() == before)
    }
}
