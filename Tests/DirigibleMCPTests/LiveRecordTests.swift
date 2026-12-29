import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `record` on a package that the app has open (decision 0048): the server gives the request and
/// the agent name to the window, and the window answer is the reply. Each call goes over a real
/// socket.
@MainActor
struct LiveRecordTests {
    /// The request reaches the `record` closure of the target with the agent name, and the answer
    /// is the reply.
    @Test func recordCallsTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        var asked: [(RecordRequest, AgentName)] = []
        let (server, folder) = try liveServer(
            studio,
            record: { request, agent, _ in
                asked.append((request, agent))
                return .started(take: 3, tracks: ["Host"], seconds: 1.5)
            })
        defer { server.stop() }

        let outcome = await send(
            folder.socket, "record", ["package": package.path, "seconds": 1.5, "arm": ["t1"], "playhead": 480])

        let text = "Take 3 records on Host for 1.5 s. The user can stop it earlier. Read session_info: the take ended "
        #expect(outcome == .reply(.result(text: text + "when recording is gone.", isError: false)), "\(outcome)")
        #expect(asked.count == 1)
        #expect(asked.first?.0 == RecordRequest(armed: ["t1"], seconds: 1.5, playhead: 480))
        #expect(asked.first?.1 == AgentName(title: "Test Agent", clientName: nil))
        await studio.settle()
    }

    /// At the reply limit, the take of a click can still come, and a take with no sheet does not stay.
    @Test func theRecordLimitNamesBothTakes() {
        #expect(
            limitMessage(tool: "record", seconds: 30)
                == "Dirigible sent nothing for 30 s. A take can still start after a Record click and a system prompt. "
                + "A take with no sheet does not stay: ask again. Tell the user to check the Dirigible window, and "
                + "read the session before you try again.")
    }
}
