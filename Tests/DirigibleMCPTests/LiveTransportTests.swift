import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The transport tools on a package that the app has open (run agent-transport, criteria C4 to
/// C14 and C18). The package has clip `c1` of 3 s on `t1` (144 000 frames at 48 kHz). The Player
/// renders offline, so a play stays where it starts until a test renders it.
@MainActor
struct LiveTransportTests {
    let package: LivePackage
    let forward = Shuttle(direction: .forward, rate: .one)

    init() throws {
        package = try LivePackage()
        try package.addTone()
    }

    func open() async throws -> Studio {
        let studio = try await package.open()
        studio.environment.playerOutput = .offline
        return studio
    }

    func call(_ tool: String, _ arguments: [String: any Sendable] = [:], on socket: URL) async -> AgentBridge.Outcome {
        await send(socket, tool, ["package": package.path].merging(arguments) { $1 })
    }

    func reply(_ text: String, isError: Bool = false) -> AgentBridge.Outcome {
        .reply(.result(text: text, isError: isError))
    }

    // MARK: C2, C4, C4b, C5, C5b

    /// The server is on and no window has the package: the bridge runs the call on the files.
    @Test(arguments: [
        ("transport_play", [String: Int]()), ("transport_stop", [:]), ("transport_locate", ["at": 10]),
    ])
    func noWindowGivesTheFilesText(tool: String, arguments: [String: Int]) async throws {
        let folder = try SocketFolder()
        let server = AgentServer(socket: folder.socket) { [] }
        server.start()
        defer { server.stop() }
        let (path, socket) = (package.path, folder.socket)

        let answer = await onThread {
            var mcp = MCPServer(route: AgentBridge(socket: socket, timeout: waitBound).route)
            return mcp.answer(callLine(tool, ["package": path].merging(arguments.mapValues { $0 as Any }) { $1 }))
        }

        let text =
            "To play, stop, or locate, open \(path) in Dirigible and turn on Let agents edit open sessions in Settings."
        #expect(toolText(answer) == (text, true))
    }

    // MARK: C6, C7

    @Test func locateWhilePlaying() async throws {
        let studio = try await open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let xml = package.url.appending(path: "session.xml")
        let (revision, bytes) = (studio.sessionRevision, try Data(contentsOf: xml))
        _ = try await studio.play(from: 24_000, to: 50_000)

        let before = await call("transport_locate", ["at": 30_000], on: folder.socket)
        let after = await call("transport_locate", ["at": 60_000], on: folder.socket)
        let end = await call("transport_locate", ["at": 144_000], on: folder.socket)

        #expect(before == reply("Playing from 30000 to 50000."), "a seek before the end keeps it: \(before)")
        #expect(after == reply("Playing from 60000 to 144000."), "a seek after the end drops it: \(after)")
        #expect(end == reply("Stopped at 144000."), "a seek at the session end stops the play: \(end)")
        #expect(studio.playback == .stopped && studio.playhead == 144_000)
        #expect(studio.sessionRevision == revision && !studio.canUndo, "a locate is no edit")
        #expect(try Data(contentsOf: xml) == bytes, "a locate writes no session")
    }

    // MARK: C11, C12, C13

    /// A held level is only in `DirigibleAudioTests`, so the state is set here.
    @Test func aBlockingRunRefusesPlay() async throws {
        let studio = try await open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let head = studio.playhead
        studio.transport = .leveling
        defer { studio.transport = .idle }
        let busy = reply(AgentBusy.task.message(package: package.path), isError: true)

        let play = await call("transport_play", ["from": 0], on: folder.socket)
        let locate = await call("transport_locate", ["at": 10], on: folder.socket)
        let stop = await call("transport_stop", on: folder.socket)

        #expect(play == busy && locate == busy, "\(play) \(locate)")
        #expect(stop == reply("Stopped at \(head.count)."), "\(stop)")
        #expect(studio.playhead == head && studio.playback == .stopped)
    }

    @Test(arguments: [AgentBusy.drag, .asking, .closing, .quit])
    func eachBusyCauseRefusesPlay(cause: AgentBusy) async throws {
        let studio = try await open()
        let (server, folder) = try liveServer(studio, busy: cause)
        defer { server.stop() }
        try await expectRefused(studio, cause, folder)
    }

    /// Play and locate give the text of the cause; stop acts in the same state.
    func expectRefused(_ studio: Studio, _ cause: AgentBusy, _ folder: SocketFolder) async throws {
        let busy = reply(cause.message(package: package.path), isError: true)
        let head = studio.playhead

        let play = await call("transport_play", ["from": 0, "to": 100], on: folder.socket)
        let locate = await call("transport_locate", ["at": 10], on: folder.socket)
        #expect(play == busy && locate == busy, "\(play) \(locate)")
        #expect(studio.playhead == head && studio.playback == .stopped)

        _ = try await studio.play(from: 24_000, to: 50_000)
        let stop = await call("transport_stop", on: folder.socket)
        #expect(studio.playback == .stopped, "stop acts in a busy window")
        #expect(stop == reply("Stopped at \(studio.playhead.count)."), "\(stop)")
    }
}
