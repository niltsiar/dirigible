import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The recording of a mic clip is never its own reference (decision 0087 D3, D4, and D8), for the
/// commands and the tools: criterion C1 h and n of run 2026-12-23-release-9-hardening.
extension DebleedCommandTests {
    static let skipLine = "1 clip had no guest speech."

    /// C1 h: a reference track with only the recording of the clip exits 1 with the text, and the
    /// package stays as it was.
    @Test func onlyTheOwnRecordingExits1() async throws {
        let (cli, tool) = (
            try Self.package(ownClip: true, callClip: false), try Self.package(ownClip: true, callClip: false)
        )
        let before = (try cli.xml(), DenoiseCommandTests.clips(cli))
        let text =
            "the bleed reduction refuses clip \"take1-1-1\": the reference track holds only the recording of its "
            + "own microphone."

        let run = try await cli.run("clip", "debleed", "PKG", "take1-1-1")
        let answers = try await mcp([toolCall(1, "clip_debleed", ["package": tool.path, "clips": ["take1-1-1"]])])

        #expect(run == CLIResult(status: 1, stdout: "", stderr: "Error: \(text)\n"), "\(run)")
        #expect(toolResult(answer(answers, id: 1)) == (text, true), "\(answers)")
        #expect((try cli.xml(), DenoiseCommandTests.clips(cli)) == before, "a refusal changed the package")
        #expect(try tool.xml() == before.0 && Self.scratch(tool).isEmpty)
    }

    /// C1 h: with the call beside it, the clip renders, and no device caption prints: the recording of
    /// the clip, which is a device recording, is not in the reference.
    @Test func theOwnRecordingBesideTheCallGivesNoCaption() async throws {
        let package = try Self.package(ownClip: true)

        let run = try await package.run("clip", "debleed", "PKG", "take1-1-1")

        let file = try DenoiseCommandTests.played("take1-1-1", in: package)
        #expect(run == CLIResult(status: 0, stdout: "take1-1-1\t\(file.id)\nReduced bleed in 1 clip.\n", stderr: ""))
    }

    /// C1 n: a repair of a clip whose stored level names only its own recording keeps the clip and
    /// tells the skip in the last line, with no count of a bleed reduction. The other clip renders. On
    /// the first clip alone, the skip is the one line, and nothing is saved.
    @Test func aRepairTellsTheSkippedClip() async throws {
        let (cli, tool) = (try Self.package(ownLevel: true), try Self.package(ownLevel: true))
        let before = try cli.xml()

        let alone = try await cli.run("clip", "repair", "PKG", "take1-1-1", "--clipping")
        let unsaved = try cli.xml() == before
        let run = try await cli.run("clip", "repair", "PKG", "take1-1-1", "take1-2-1", "--clipping")
        let answers = try await mcp([
            toolCall(
                1, "clip_repair", ["package": tool.path, "clips": ["take1-1-1", "take1-2-1"], "clipping": 99])
        ])

        #expect(alone == CLIResult(status: 0, stdout: "\(Self.skipLine)\n", stderr: ""), "\(alone)")
        #expect(unsaved, "a repair that kept each clip saved the session")
        #expect(run.status == 0 && run.stderr == "", "\(run)")
        let lines = run.stdout.split(separator: "\n")
        #expect(lines.first?.hasPrefix("take1-2-1\t") == true && lines.last == Self.skipLine[...], "\(run)")
        #expect(!run.stdout.contains("Reduced bleed"), "\(run)")
        #expect(toolResult(answer(answers, id: 1)) == (String(run.stdout.dropLast()), false), "\(answers)")
        #expect(try DenoiseCommandTests.played("take1-1-1", in: cli).id == "mic RB")
    }
}
