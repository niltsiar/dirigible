import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// The `match` of the tool `transcript_correct` (run correct-all-places, criterion C8): the text of the command, on the
/// files and in the app.
struct MCPCorrectMatchTests {
    func package() throws -> TemporaryPackage { try TemporaryPackage(CorrectMatchCommandTests.session()) }

    func call(
        _ arguments: [String: Any], at path: String, socket: URL? = nil
    ) async throws -> (text: String, isError: Bool) {
        let all = arguments.merging(["package": path]) { $1 }
        return toolResult(answer(try await mcp([toolCall(1, "transcript_correct", all)], socket: socket), id: 1))
    }

    @Test func theToolGivesTheTextOfTheCommandOnTheFiles() async throws {
        let (tool, cli) = (try package(), try package())
        let result = try await call(["match": "pod cast", "text": "podcast"], at: tool.path)
        let command = try await cli.run("transcript", "correct", "PKG", "--match", "pod cast", "--text", "podcast")
        #expect(result == (String((command.stdout + command.stderr).dropLast()), false), "\(result) \(command)")
        #expect(result.text.contains("Not corrected: 1.5.144000@H 1.6.168000@R (Pod cast): "), "\(result)")
        #expect(try tool.holdsTheSameSession(as: cli))

        let both = try await call(["match": "C", "occurrences": ["1.1.48000@H"], "text": "a"], at: tool.path)
        #expect(both == ("Give the occurrences or match, not both.", true), "\(both)")
        let neither = try await call(["text": "a"], at: tool.path)
        #expect(neither == ("Give the occurrences or match.", true), "\(neither)")
        #expect(try tool.holdsTheSameSession(as: cli))
    }

    @MainActor
    @Test func theToolGivesTheTextOfTheCommandInTheApp() async throws {
        let (live, cli) = (try package(), try package())
        let studio = try await Studio.open(live.url)
        let folder = try SocketFolder()
        let server = AgentServer(socket: folder.socket) { [AgentTarget(studio: studio)] }
        server.start()
        defer { server.stop() }
        let before = studio.session.words().map(\.text)

        let result = try await call(["match": "cast", "text": "casts"], at: live.path, socket: folder.socket)
        let command = try await cli.run("transcript", "correct", "PKG", "--match", "cast", "--text", "casts")

        #expect(result == ("Corrected 2 places.", false) && command.stdout == "Corrected 2 places.\n", "\(result)")
        #expect(studio.session.words().map(\.text) == ["C,", "pod", "casts.", "C#", "Pod", "casts"])
        try studio.undo()
        #expect(studio.session.words().map(\.text) == before)
        await studio.settle()
    }
}
