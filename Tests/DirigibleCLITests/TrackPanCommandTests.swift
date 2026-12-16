import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible track pan` and the `track_pan` tool on the files (decision 0085 D8, C8). The package
/// has the mono track `t1` and the stereo track `t2`, with no clip, each at the center.
struct TrackPanCommandTests {
    static func package() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "t1", layout: .mono)
        try session.addTrack("t2", name: "t2", layout: .stereo)
        return try TemporaryPackage(session)
    }

    func call(_ package: TemporaryPackage, _ arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        let answers = try await mcp([toolCall(1, "track_pan", arguments.merging(["package": package.path]) { $1 })])
        return toolResult(answer(answers, id: 1))
    }

    /// The ends of the range set the pan of the named track only, on a mono and a stereo track. Back
    /// at 0, the track writes no `pan` attribute (decision 0085 D7).
    @Test func theEndsOfTheRangeSetThePan() async throws {
        let package = try Self.package()
        for (track, position) in [("t1", -100), ("t2", 100), ("t1", 100), ("t2", -100)] {
            let other = track == "t1" ? "t2" : "t1"
            let before = try package.read().track(TrackID(other))?.pan

            let run = try await package.run("track", "pan", "PKG", track, "--position", "\(position)")
            let session = try package.read()

            #expect(run.status == 0 && run.stdout.isEmpty, "C8: \(track) \(position): \(run)")
            #expect(session.track(TrackID(track))?.pan.position == position, "C8: \(track) \(position)")
            #expect(session.track(TrackID(other))?.pan == before, "C8: only \(track) changes")
        }
        for track in ["t1", "t2"] {
            let run = try await package.run("track", "pan", "PKG", track, "--position", "0")
            #expect(run.status == 0, "\(run)")
        }
        #expect(!String(decoding: try package.xml(), as: UTF8.self).contains("pan="), "the center writes no pan")
    }

    /// A position out of range, or no position, exits 64 and changes nothing.
    @Test(arguments: [["--position", "101"], ["--position", "-101"], ["--position", "1.5"], []])
    func aBadOrMissingPositionExits64(options: [String]) async throws {
        let package = try Self.package()
        let before = try package.xml()

        let run = try await package.run(["track", "pan", "PKG", "t1"] + options)

        #expect(run.status == 64, "C8: \(options): \(run)")
        if !options.isEmpty { #expect(run.stderr.contains("A pan is a whole number from -100 to 100."), "\(run)") }
        #expect(try package.xml() == before, "C8: \(options) changed session.xml")
    }

    /// An unknown track exits 1 with its name and changes nothing.
    @Test func anUnknownTrackExits1AndChangesNothing() async throws {
        let package = try Self.package()
        let before = try package.xml()

        let run = try await package.run("track", "pan", "PKG", "ghost", "--position", "-30")

        #expect(run.status == 1 && run.stderr.contains("ghost"), "C8: \(run)")
        #expect(try package.xml() == before, "C8: an unknown track leaves session.xml as it was")
    }

    /// The tool gives the session of the command for the same values, and a bad value as an error
    /// that changes nothing.
    @Test func theToolGivesTheSessionOfTheCommand() async throws {
        let (cli, tool) = (try Self.package(), try Self.package())
        for (track, position) in [("t1", -100), ("t2", 100), ("t1", 30)] {
            let run = try await cli.run("track", "pan", "PKG", track, "--position", "\(position)")
            let answer = try await call(tool, ["track": track, "position": position])

            try #require(run.status == 0, "\(track) \(position): \(run)")
            #expect(!answer.isError, "C8: \(track) \(position): \(answer)")
            #expect(try cli.holdsTheSameSession(as: tool), "C8: \(track) \(position): the tool and the command differ")
        }
        let before = try tool.xml()
        for position in [101, -101] {
            let refused = try await call(tool, ["track": "t1", "position": position])
            #expect(refused.isError && refused.text.contains("-100 to 100"), "C8: \(position): \(refused)")
        }
        let unknown = try await call(tool, ["track": "ghost", "position": 10])
        #expect(unknown.isError && unknown.text.contains("ghost"), "C8: \(unknown)")
        #expect(try tool.xml() == before)
    }

    /// The skill line names each argument of `track_pan`, so a new argument fails here until the line
    /// names it. The manual has no room for the line under its 6000 characters.
    @Test func theSkillNamesEachPanArgument() throws {
        let tool = try #require(Tool.all.first { $0.name == "track_pan" })
        let missing = tool.params.map(\.key).filter { !AgentManual.panLine.contains("`\($0)`") }
        #expect(missing.isEmpty, "the pan line does not name \(missing)")
        #expect(AgentManual.skill.contains(AgentManual.panLine))
        #expect(!AgentManual.manual(pathLine: "x").contains(AgentManual.panLine))
    }
}
