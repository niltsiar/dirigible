import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The tool `batch` on a package that the app has open (decision 0063): the calls are one
/// `Studio.edit`, so they are one undo step of the agent and one autosave. Each call goes over a
/// real socket. Fixture: `LivePackage` (`t1`, `t2`) with file `f` and clip `a` on `t1`, 0 to 96000.
@MainActor
struct LiveBatchTests {
    typealias Call = [String: any Sendable]

    static func call(_ tool: String, _ arguments: Call = [:]) -> Call { ["tool": tool, "arguments": arguments] }
    static let addT2 = call("track_add", ["id": "T2", "name": "A", "layout": "mono"])
    static let fade = call("clip_fade", ["clip": "a", "in": 480])
    static let badRename = call("track_rename", ["track": "X", "name": "Y"])
    static let agent = AgentName(title: "Test Agent", clientName: nil)

    static func package() throws -> LivePackage {
        let package = try LivePackage()
        var session = try Session(contentsOf: package.url)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 96_000))
        try session.place(Clip(id: "a", file: "f", start: 0, offset: 0, length: 96_000), on: "t1")
        try session.write(to: package.url)
        return package
    }

    static func reply(_ text: String, isError: Bool = false) -> AgentBridge.Outcome {
        .reply(.result(text: text, isError: isError))
    }

    static func refused(_ index: Int, _ tool: String, _ text: String) -> AgentBridge.Outcome {
        reply("calls[\(index)] \(tool) failed, so the batch changed nothing: \(text)", isError: true)
    }

    func batch(_ calls: [Call], to socket: URL, package: LivePackage) async -> AgentBridge.Outcome {
        await send(socket, "batch", ["package": package.path, "calls": calls])
    }

    @Test func aSettlingStudioRefusesTheBatch() async throws {
        let package = try Self.package()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (gate, held) = await holdWriteTurn(studio)
        let settled = Task { await studio.settle() }
        await until("settle did not start") { studio.settling }

        let outcome = await batch([Self.addT2], to: folder.socket, package: package)

        #expect(outcome == Self.reply(AgentBusy.task.message(package: package.path), isError: true), "\(outcome)")
        gate.open()
        await held.value
        await settled.value
        #expect(studio.session.track("T2") == nil)
    }

    /// C11: a later call sees the session that the calls before it made.
    @Test func aLaterCallSeesAnEarlierCall() async throws {
        let package = try Self.package()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let marker = { (name: String, extra: Call) in
            Self.call("marker_set", ["id": "M", "name": name].merging(extra) { $1 })
        }

        let pair = await batch([marker("A", ["at": 0]), marker("B", [:])], to: folder.socket, package: package)
        #expect(pair == Self.reply("calls[0] marker_set: M\ncalls[1] marker_set: M"), "BATCH-S3-7 \(pair)")
        #expect(studio.session.markers["M"]?.name == "B" && studio.session.markers["M"]?.position == 0)

        let cleared = await batch(
            [marker("C", ["at": 5, "image": ""]), marker("D", [:])], to: folder.socket, package: package)
        #expect(cleared == Self.reply("calls[0] marker_set: M\ncalls[1] marker_set: M"), "\(cleared)")
        #expect(studio.session.markers["M"]?.name == "D")

        let tracks = await batch(
            [Self.addT2, Self.call("track_rename", ["track": "T2", "name": "B"])], to: folder.socket,
            package: package)
        #expect(tracks == Self.reply("calls[0] track_add: T2\ncalls[1] track_rename: OK"), "\(tracks)")
        await studio.settle()
    }
}
