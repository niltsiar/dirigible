import Foundation
import Testing
import os

@testable import DirigibleMCP

/// The frames of a long call and their failures (code gate 1 of run 7b, items 2 and 8).
@MainActor
struct BridgeKeepAliveTests {
    /// C9: a close during `export` or `render` keeps the lost file text.
    @Test(arguments: ["export", "render"])
    func aClosedExportKeepsTheLostFileText(tool: String) async throws {
        let app = try FakeApp { _ in .close }
        let socket = app.socket
        let answer = await onThread {
            var server = MCPServer(route: AgentBridge(socket: socket, timeout: .seconds(5)).route)
            return server.answer(progressCall(tool, ["package": "/x.dirigible", "out": "/tmp/x.wav"]))
        }
        let text =
            "The connection to Dirigible closed during the call. The \(tool) can still write its file: check the "
            + "output file, and read the session before you try again."
        #expect(toolText(answer) == (text, true))
    }

    /// Item 8: a frame that the listener cannot write ends the connection and cancels its call.
    /// The client reads nothing, so the keep-alive frames of the long call fill the socket buffer.
    @Test func aFailedFrameWriteEndsTheConnection() async throws {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let folder = try SocketFolder()
        let listener = try openListener(folder.socket, keepAlive: .milliseconds(1)) { _, report in
            report(0.5)
            try? await Task.sleep(for: .seconds(120))
            cancelled.withLock { $0 = Task.isCancelled }
            return .result(text: "late", isError: false)
        }
        defer { listener.stop() }
        let client = try #require(Client(folder.socket))
        client.send(
            MCPServer.encode([
                "tool": "loudness", "arguments": ["package": "/x.dirigible"], "client": [String: String](),
            ]))

        await until("the failed frame write did not end the call") { cancelled.withLock { $0 } }
        withExtendedLifetime(client) {}
    }
}
