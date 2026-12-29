import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The tool `episode_tag` of `dirigible mcp` on the files (criterion C14 of run complete-tags).
struct MCPEpisodeTagTests {
    /// The tool writes the bytes of the command, and its text is the warnings of the command with the name
    /// of its own argument.
    @Test func theToolWritesTheFileOfTheCommand() async throws {
        let commands = try EpisodeTagCommandTests()
        let (package, cli) = (commands.package, commands.mp3)
        let tool = package.folder.appending(path: "tool.mp3")
        let old = try EpisodeTagCommandTests.titled([0] + Array("Part 1".utf8)) + EpisodeTagCommandTests.id3v1
        for url in [cli, tool] { try old.write(to: url) }
        let xml = try package.xml()
        func call(_ id: Int, _ arguments: [String: Any]) -> String {
            toolCall(id, "episode_tag", arguments.merging(["package": package.path]) { $1 })
        }

        let run = try await commands.tag(cli, "--track-number", "2")
        let answers = try await mcp([
            call(1, ["path": tool.path, "track_number": 2]), call(2, ["path": tool.path, "title": "Part 2"]),
            call(3, ["path": "tool.mp3"]), call(4, ["path": tool.path, "track_number": 100_000]),
        ])

        #expect(run.status == 0)
        let endTag =
            "Warning: \(tool.path) also has an ID3v1 tag at its end, with its old values. "
            + "Dirigible did not change it."
        let title =
            "Warning: the title of \(tool.path) was \"Part 1\" and is now \"Episode\". To set another title, "
            + "call the tool again with title."
        let number =
            "Warning: the track number of \(tool.path) was \"2\" and is now \"12\". To set another track number, "
            + "call the tool again with track_number."
        #expect(toolResult(answer(answers, id: 1)) == ("\(title)\n\(endTag)", false))
        #expect(toolResult(answer(answers, id: 2)) == ("\(number)\n\(endTag)", false))
        #expect(toolResult(answer(answers, id: 3)) == ("The argument \"path\" must be an absolute path.", true))
        #expect(
            toolResult(answer(answers, id: 4))
                == ("An episode or season number is from 1 to 99999, not 100000.", true))
        #expect(try EpisodeTagCommandTests.texts(tool)["TIT2"] == "Part 2")
        _ = try await commands.tag(cli, "--title", "Part 2")
        #expect(try Data(contentsOf: tool) == Data(contentsOf: cli), "the tool and the command differ")
        #expect(try package.xml() == xml, "the tool wrote the session")
    }
}
