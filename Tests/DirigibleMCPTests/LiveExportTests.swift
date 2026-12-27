import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `export` on a package that the app has open: it runs through `Studio.export` (decision 0049,
/// C9). The package has clip `c1` of 3 s, so the export has three chunks.
@MainActor
struct LiveExportTests {
    let package: LivePackage
    var out: URL { package.folder.appending(path: "mix.wav") }
    var arguments: [String: String] { ["package": package.path, "out": out.path] }

    init() throws {
        package = try LivePackage()
        try package.addTone()
    }

    /// The files beside the package.
    func outputs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.folder.path).filter { $0 != "Show.dirigible" }
    }

    /// Opens the studio with its export held by `hold`, and starts a server for it.
    func open(_ hold: Gate, sheetCause: @escaping @MainActor () -> AgentBusy? = { nil }) async throws -> (
        Studio, AgentServer, SocketFolder
    ) {
        let studio = try await package.open()
        studio.environment.exportChunk = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio, sheetCause: sheetCause)
        return (studio, server, folder)
    }

    /// A cancel line on stdin closes the bridge, the listener cancels the call task, and the
    /// export ends with no file and no answer.
    @Test func aCancelOfTheCallEndsTheExport() async throws {
        let hold = Gate(at: 2)
        defer { hold.open() }
        let (studio, server, folder) = try await open(hold)
        defer { server.stop() }
        let stdin = try StdinPipe()
        stdin.put(progressCall("export", arguments, id: 7))
        let task = answers(folder.socket, stdin)
        await until("the export does not hold") { hold.isHeld && server.connected == 1 }
        stdin.put(cancelLine(7))
        // The listener cancels the call task before it counts the closed connection.
        await until("the bridge did not close") { server.connected == 0 }
        hold.open()
        await until("the export did not end") { studio.exportProgress == nil }
        stdin.closeWrite()
        let all = await task.value
        // The pipe closes its read end when it goes, so it lives until the server thread ends.
        withExtendedLifetime(stdin) {}

        #expect(all.count == 2 && all.allSatisfy { $0 == nil }, "the cancelled export got an answer: \(all)")
        #expect(try outputs() == [], "a cancelled export left a file")
        await studio.settle()
    }

    /// E11: `preset` is one job of the window, as `split`: the window has the file in hand and the
    /// preset list, and the reply is the text of the command.
    @Test func aLivePresetSetRunsInTheWindowJob() async throws {
        let (hold, parts) = (Gate(), package.folder)
        defer { hold.open() }
        let studio = try await package.open()
        studio.environment.exportChunk = { hold.waitOnce(when: hasItem(in: parts, prefix: ".Ep.mp3")) }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let set = package.folder.appending(path: "Ep").path
        let arguments: [String: any Sendable] = ["package": package.path, "out": set, "preset": ["master", "podcast"]]
        let socket = folder.socket
        let call = Task { await send(socket, "export", arguments) }
        await until("the set does not hold in file 2") { hold.isHeld }
        await until("the window has no file in hand") { studio.exportFile?.number == 2 }

        #expect(studio.exportFile?.count == 2 && studio.exportFile?.name == "Ep.mp3")
        #expect(studio.exportPresetRefs == [.builtIn(.master), .builtIn(.podcast)])
        #expect(studio.exportProgress != nil, "the set is the one export job of the window")
        hold.open()
        let outcome = await call.value

        guard case .reply(.result(let text, let isError)) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(!isError && text.hasPrefix(set + ".wav\n" + set + ".mp3\tloudness "), "\(text)")
        #expect(try outputs().sorted() == ["Ep.mp3", "Ep.wav"])
        #expect(studio.exportProgress == nil && studio.exportPresetRefs == nil)
        await studio.settle()
    }
}

extension LiveExportTests {
    /// A live `chapters_export` writes the chapters of the
    /// session of the window. The write turn is held, so the files do not have the chapter. A
    /// dialog refuses the call first, as `export`: only `liveJob` reads the dialog.
    @Test func aLiveChaptersExportReadsTheOpenSession() async throws {
        let studio = try await package.open()
        let shown = OSAllocatedUnfairLock(initialState: true)
        let (server, folder) = try liveServer(studio, sheetCause: { shown.withLock { $0 } ? .dialog : nil })
        defer { server.stop() }
        let (gate, held) = await holdWriteTurn(studio)
        defer { gate.open() }
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMarker(Marker(id: "a", name: "Intro", position: 0, kind: .chapter))
        }
        let (text, json) = (package.folder.appending(path: "show.txt"), package.folder.appending(path: "show.json"))

        let refused = await send(folder.socket, "chapters_export", ["package": package.path, "out": text.path])
        shown.withLock { $0 = false }
        let written = await send(folder.socket, "chapters_export", ["package": package.path, "out": text.path])
        let both = await send(folder.socket, "chapters_export", ["package": package.path, "out": json.path])

        #expect(refused == .reply(.result(text: AgentBusy.dialog.message(package: package.path), isError: true)))
        #expect([written, both] == Array(repeating: .reply(.result(text: "OK", isError: false)), count: 2))
        #expect(try String(contentsOf: text, encoding: .utf8) == "00:00:00 Intro\n")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
        #expect((file["chapters"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["Intro"])
        #expect(
            try Session(contentsOf: package.url).markers.isEmpty, "the autosave waits, so the files have no chapter")
        gate.open()
        await held.value
        await studio.settle()
    }
}
