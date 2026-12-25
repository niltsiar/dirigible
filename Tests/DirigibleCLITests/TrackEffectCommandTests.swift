import DirigibleCore
import Foundation
import Testing

/// The rules that `dirigible track compressor`, `deess`, `gate`, and `eq` share (decision 0084 D7).
/// The package has the mono tracks `t1` and `t2` with no clip and no effect.
struct TrackEffectCommandTests {
    /// No option, or no track, exits 64 and changes nothing.
    @Test(arguments: [
        ("compressor", ["--amount", "50"], "Give an amount or a bypass."),
        ("deess", ["--cut", "10"], "Give a cut, a frequency, or a bypass."),
        ("gate", ["--threshold", "-50"], "Give a threshold, a range, or a bypass."),
        ("eq", ["--mid", "3000:2:1"], "Give a preset, a high-pass, a band, or a bypass."),
    ])
    func noOptionOrNoTrackExits64(command: String, value: [String], rule: String) async throws {
        let package = try TrackCompressorCommandTests.package()
        let before = try package.xml()

        let none = try await package.run("track", command, "PKG", "t1")
        let noTrack = try await package.run(["track", command, "PKG"] + value)

        #expect(none.status == 64 && none.stderr.contains(rule), "\(none)")
        #expect(noTrack.status == 64 && noTrack.stderr.contains("Give one or more tracks."), "\(noTrack)")
        #expect(try package.xml() == before)
    }

    /// An unknown track exits 1 with its name, and the known track named with it does not change.
    @Test(arguments: [
        ("compressor", ["--amount", "50"]), ("deess", ["--cut", "10"]), ("gate", ["--threshold", "-50"]),
        ("eq", ["--preset", "voice"]),
    ])
    func anUnknownTrackExits1AndChangesNothing(command: String, value: [String]) async throws {
        let package = try TrackCompressorCommandTests.package()
        let before = try package.xml()

        let run = try await package.run(["track", command, "PKG", "t1", "ghost"] + value)

        #expect(run.status == 1 && run.stderr.contains("ghost"), "\(run)")
        #expect(try package.xml() == before, "an unknown track leaves session.xml as it was")
    }
}

/// Each step through `dirigible track <command>` on `cli` and through the `track_<command>` tool on
/// `tool` gives the same lines and the same session.
func expectToolMatchesCommand(
    _ command: String, cli: TemporaryPackage, tool: TemporaryPackage,
    steps: [(command: [String], arguments: [String: Any])], sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for step in steps {
        let run = try await cli.run(["track", command, "PKG"] + step.command)
        let answer = try await callTool("track_\(command)", step.arguments, on: tool)

        try #require(run.status == 0, "\(step.command): \(run)", sourceLocation: sourceLocation)
        #expect(
            answer == (String(run.stdout.dropLast()), false), "\(step.command): \(answer)",
            sourceLocation: sourceLocation)
        #expect(
            try cli.holdsTheSameSession(as: tool), "\(step.command): the tool and the command differ",
            sourceLocation: sourceLocation)
    }
}
