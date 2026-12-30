import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// The tool `transcript_correct` (run correct-words, criterion C11): the text of the command, on the files and in
/// the app.
struct MCPTranscriptCorrectTests {
    func package() throws -> TemporaryPackage { try TemporaryPackage(TranscriptCorrectCommandTests.session()) }

    /// The text of one `transcript_correct` call on the package at `path`.
    func correct(
        _ occurrences: [String], to text: String, at path: String, socket: URL? = nil
    ) async throws -> (text: String, isError: Bool) {
        let arguments: [String: Any] = ["package": path, "occurrences": occurrences, "text": text]
        let answers = try await mcp([toolCall(1, "transcript_correct", arguments)], socket: socket)
        return toolResult(answer(answers, id: 1))
    }

    @Test func theToolGivesTheTextOfTheCommandOnTheFiles() async throws {
        let (tool, cli) = (try package(), try package())
        let words = TranscriptCorrectCommandTests.words

        let joined = try await correct(Array(words.prefix(2)), to: "podcast", at: tool.path)
        let cliJoined = try await cli.run("transcript", "correct", "PKG", words[0], words[1], "--text", "podcast")
        #expect(joined == (String(cliJoined.stdout.dropLast()), false), "\(joined) \(cliJoined)")

        let removed = try await correct([words[2]], to: "", at: tool.path)
        let cliRemoved = try await cli.run("transcript", "correct", "PKG", words[2], "--text", "")
        #expect(removed == ("Removed 1 word.", false) && cliRemoved.stdout == "Removed 1 word.\n", "\(removed)")
        #expect(try tool.holdsTheSameSession(as: cli))

        let stale = try await correct([words[2]], to: "a", at: tool.path)
        let cliStale = try await cli.run("transcript", "correct", "PKG", words[2], "--text", "a")
        #expect(stale == (errorText(cliStale), true) && cliStale.status == 1, "\(stale) \(cliStale)")
        let malformed = try await correct(["x"], to: "a", at: tool.path)
        #expect(malformed.isError && malformed.text.contains("x is not a word"), "\(malformed)")
    }

    @MainActor
    @Test func theToolGivesTheTextOfTheCommandInTheApp() async throws {
        let (live, cli) = (try package(), try package())
        let studio = try await Studio.open(live.url)
        let folder = try SocketFolder()
        let server = AgentServer(socket: folder.socket) { [AgentTarget(studio: studio)] }
        server.start()
        defer { server.stop() }
        let words = TranscriptCorrectCommandTests.words

        let joined = try await correct(Array(words.prefix(2)), to: "podcast", at: live.path, socket: folder.socket)
        let cliJoined = try await dirigible(
            "transcript", "correct", cli.path, words[0], words[1], "--text", "podcast")

        #expect(joined == (String(cliJoined.stdout.dropLast()), false), "\(joined) \(cliJoined)")
        #expect(studio.session.words().map(\.text) == ["podcast", "today"])
        try studio.undo()
        #expect(studio.session.words().map(\.text) == ["pod", "cast", "today"])
        await studio.settle()
    }
}
