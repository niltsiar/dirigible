import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleMCP

/// The app server in the app (decision 0046, criteria C1, C4, C12, and C17 of run
/// 2026-10-12-mcp-in-app): the Quit order, the busy windows, the agent mark, and no view change.
@Suite(.serialized) @MainActor struct AgentWiringTests {
    let folder: TemporaryFolder
    let socketFolder: SocketFolder
    let socket: URL
    let app: AppDelegate

    init() throws {
        folder = try TemporaryFolder()
        socketFolder = try SocketFolder()
        socket = socketFolder.socket
        app = AppDelegate(recordings: nil, agentSocket: socket)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func call(_ tool: String, _ arguments: [String: any Sendable]) async -> AgentBridge.Outcome {
        await agentCall(tool, arguments, on: socket)
    }

    /// C1: Quit stops the server after its cancel gates; a cancelled Quit starts it again when the
    /// stored switch is on.
    @Test func cancelledQuitKeepsTheSocket() async throws {
        let preferences = TemporaryDefaults()
        let app = AppDelegate(recordings: nil, defaults: preferences.defaults, agentSocket: socket)
        app.setAgents(true)
        let model = await app.open(try folder.package("quit"))
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment.saveSession = { _, _ throws(SessionFileError) in throw .writeFailed(step: "test", errno: EIO)
        }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.addTrack("t1", name: "Host", layout: .mono) }
        var replied: Bool?
        var busyAtTheQuestion: [AgentBusy?] = []
        app.confirmQuit = { _, _, _ in
            busyAtTheQuestion = app.agentTargets().map(\.busy)
            return false
        }
        app.replyToTerminate = { replied = $0 }

        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        #expect(app.agents.state == .off, "C1: the server stops before the settle")
        await until("the Quit asks") { replied != nil }

        #expect(replied == false)
        #expect(busyAtTheQuestion == [.quit], "C4: a Quit refuses agent edits")
        await until("C1: a cancelled Quit keeps the server") { app.agents.state == .listening }
        #expect(FileManager.default.fileExists(atPath: socket.path))
        app.setAgents(false)
        await model.close()
        model.closeAnyway()
    }

    /// C4: a window that closes refuses agent edits. The test holds the settle of the close with
    /// a write turn.
    @Test func closingWindowRefusesEdits() async throws {
        let model = await app.open(try folder.package("closing"))
        let studio = try #require(await model.opened() ? model.studio : nil)
        #expect(app.agentTargets().map(\.busy) == [nil])
        let gate = AsyncGate()
        defer { gate.open() }
        let held = Task { await studio.serialized { await gate.wait() } }
        await gate.entered()

        let closing = Task { await model.close() }
        await until("the close did not start") { studio.settling }
        #expect(app.agentTargets().map(\.busy) == [.closing], "C4: a closing window refuses agent edits")
        gate.open()
        await held.value
        await closing.value
    }

    /// Code gate 1 item 1: a window with a step of Export shows a dialog, so the app refuses an
    /// agent export, whose sheet could not show (decision 0049).
    @Test func anExportStepIsADialog() async throws {
        let model = await app.open(try folder.package("dialog"))
        let studio = try #require(await model.opened() ? model.studio : nil)
        #expect(app.agentTargets().first { $0.studio === studio }?.sheetCause() == nil)
        model.exportStep = .choosing
        #expect(
            app.agentTargets().first { $0.studio === studio }?.sheetCause() == .dialog, "the save panel is a dialog")
        model.exportStep = nil
        await model.close()
    }

    /// C4: an agent edit during a lane drag is refused, so it never joins the drag's undo step.
    @Test func dragRefusesEdits() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 20)
        let (model, studio, _, view) = try await openLanes(app, package)
        app.agents.start()
        defer { app.agents.stop() }
        view.viewWillMove(toWindow: nil)
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 100, y: 20), in: view))
        try #require(view.gesture.isActive, "a lane gesture")
        let track = try #require(studio.session.tracks.first?.id.rawValue)

        let outcome = await call("track_rename", ["package": package.path, "track": track, "name": "Agent"])

        #expect(outcome == .reply(.result(text: AgentBusy.drag.message(package: package.path), isError: true)))
        #expect(studio.session.tracks.first?.name != "Agent")
        _ = view.cancelGesture()
        await model.close()
    }

    /// C12: the mark stays while one of two bridges is connected, shows in a window that opens
    /// while an agent is connected, and leaves each window when the switch turns off.
    @Test func agentMarkFollowsTheCountAndTheSwitch() async throws {
        let first = await app.open(try folder.package("mark-1"))
        _ = try #require(await first.opened() ? first.studio : nil)
        let mark = try #require(first.chrome?.agentMark)
        app.agents.start()
        defer { app.agents.stop() }
        let one = AgentBridge(socket: socket, timeout: waitBound)
        let two = AgentBridge(socket: socket, timeout: waitBound)
        #expect(one.connect())
        #expect(two.connect())
        await until("two bridges show the mark") { app.agents.connected == 2 && shown(mark) }

        one.disconnect()
        await until("one bridge stays") { app.agents.connected == 1 }
        #expect(shown(mark), "C12: the mark left with one bridge still connected")

        let second = await app.open(try folder.package("mark-2"))
        _ = try #require(await second.opened() ? second.studio : nil)
        let other = try #require(second.chrome?.agentMark)
        await until("C12: a window that opens while an agent is connected shows the mark") { shown(other) }

        app.agents.stop()
        await until("C12: the switch off takes the mark from each window") { !shown(mark) && !shown(other) }
        two.disconnect()
        await second.close()
        await first.close()
    }

    /// A hidden trailing accessory still draws (probe), so the mark is in the title bar only while
    /// an agent is connected.
    private func shown(_ mark: NSTitlebarAccessoryViewController) -> Bool {
        mark.view.window != nil && !mark.view.isHiddenOrHasHiddenAncestor
    }

    /// C17: an agent edit moves no playhead, selection, scroll, or zoom.
    @Test func agentEditKeepsTheView() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 20)
        let (model, studio, _, view) = try await openLanes(app, package)
        app.agents.start()
        defer { app.agents.stop() }
        let before = (studio.playhead, model.timeline.selection, view.origin, view.framesPerPoint)
        let track = try #require(studio.session.tracks.first?.id.rawValue)

        let outcome = await call("track_rename", ["package": package.path, "track": track, "name": "Agent"])

        #expect(outcome == .reply(.result(text: "OK", isError: false)))
        #expect(studio.session.tracks.first?.name == "Agent")
        #expect(studio.undoAgent?.name == "Test Agent")
        #expect(studio.playhead == before.0)
        #expect(model.timeline.selection == before.1)
        #expect(view.origin == before.2 && view.framesPerPoint == before.3)
        await model.close()
    }

    /// C17: four calls at once, each on its own bridge connection, each answer within the bridge
    /// timeout. The session then has both names, both new tracks, and four more undo steps.
    @Test func fourCallsAtOnceEachAnswer() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 2, seconds: 1)
        let (model, studio, _, _) = try await openLanes(app, package)
        app.agents.start()
        defer { app.agents.stop() }
        let ids = studio.session.tracks.map(\.id.rawValue)
        let steps = studio.history.entries.count

        async let renameOne = call("track_rename", ["package": package.path, "track": ids[0], "name": "One"])
        async let renameTwo = call("track_rename", ["package": package.path, "track": ids[1], "name": "Two"])
        async let addA = call("track_add", ["package": package.path, "name": "Added A", "layout": "mono"])
        async let addB = call("track_add", ["package": package.path, "name": "Added B", "layout": "mono"])
        let outcomes = await [renameOne, renameTwo, addA, addB]

        for outcome in outcomes {
            guard case .reply(.result(let text, let isError)) = outcome else {
                Issue.record("no reply: \(outcome)")
                continue
            }
            #expect(!isError, "\(text)")
        }
        #expect(Set(studio.session.tracks.map(\.name)) == ["One", "Two", "Added A", "Added B"])
        #expect(studio.session.tracks.count == 4)
        #expect(studio.history.entries.count == steps + 4)
        await model.close()
    }

    // MARK: What an agent gets while the window cannot show the sheet of its call

    enum Dialog: CaseIterable {
        case exportPanel, alert, sheet
    }

    /// The window shows a dialog that only the user clears: `export` gets the text that asks the
    /// user, and writes no file. After the dialog goes, the same call writes it.
    @Test(arguments: Dialog.allCases) func aDialogAsksTheUserToCloseIt(dialog: Dialog) async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        try Data(count: 64).write(to: package.appending(path: "Clips/stray-\(UUID().uuidString).wav"))
        let (model, _, window, _) = try await openLanes(app, package)
        app.agents.start()
        defer { app.agents.stop() }
        let out = folder.url.appending(path: "mix.wav")
        let arguments: [String: any Sendable] = ["package": package.path, "out": out.path]
        switch dialog {
        case .exportPanel: model.exportStep = .choosing
        case .alert: model.alert = .error(.busy)
        case .sheet: model.removeUnusedFiles()
        }
        if dialog != .exportPanel { await until("the dialog shows") { window.attachedSheet != nil } }

        let refused = await call("export", arguments)

        let text =
            "\(package.path) is busy in Dirigible: its window shows an alert, a sheet, or a panel. "
            + "Ask the user to finish or close it in Dirigible, then try again."
        #expect(refused == .reply(.result(text: text, isError: true)))
        #expect(!FileManager.default.fileExists(atPath: out.path), "the export ran")
        model.exportStep = nil
        model.alert = nil
        model.unusedFiles = nil
        await until("the dialog goes") { window.attachedSheet == nil }

        let written = await call("export", arguments)

        #expect(written == .reply(.result(text: "OK", isError: false)))
        #expect(FileManager.default.fileExists(atPath: out.path), "the export wrote no file")
        await model.close()
    }

    /// The text of a refusal that asks the user to end the dialog.
    func dialogText(_ package: URL) -> String {
        "\(package.path) is busy in Dirigible: its window shows an alert, a sheet, or a panel. "
            + "Ask the user to finish or close it in Dirigible, then try again."
    }

    func addMarker(_ id: String, to package: URL) async -> AgentBridge.Outcome {
        await call("marker_set", ["package": package.path, "id": id, "name": "Intro", "at": 4_800])
    }

    /// A short edit, a long edit, and a batch under a dialog get the text that asks the user. The
    /// session does not change, and a typed name stays typed. A read goes on, and so does an edit in
    /// another window.
    @Test(arguments: Dialog.allCases) func aDialogRefusesAnEdit(dialog: Dialog) async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, noise: true)
        try Data(count: 64).write(to: package.appending(path: "Clips/stray-\(UUID().uuidString).wav"))
        let other = try folder.package("other")
        let second = await app.open(other)
        try #require(await second.opened())
        let (model, studio, window, _) = try await openLanes(app, package)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m0", name: "Old", position: 0, kind: .marker))
        }
        app.agents.start()
        defer { app.agents.stop() }
        switch dialog {
        case .exportPanel: model.exportStep = .choosing
        case .alert: model.alert = .error(.busy)
        case .sheet: model.removeUnusedFiles()
        }
        if dialog != .exportPanel { await until("the dialog shows") { window.attachedSheet != nil } }
        let draft = MarkerDraft(marker: "m0", field: .name, shown: "Old", text: "Typed")
        model.markerDraft = draft
        let before = studio.session
        let step: [String: any Sendable] = ["id": "m2", "name": "Two", "at": 9_600]
        let steps: [[String: any Sendable]] = [["tool": "marker_set", "arguments": step]]
        let refusal = AgentBridge.Outcome.reply(.result(text: dialogText(package), isError: true))

        #expect(await addMarker("m1", to: package) == refusal)
        #expect(await call("level", ["package": package.path]) == refusal)
        #expect(await call("batch", ["package": package.path, "calls": steps]) == refusal)
        guard case .reply(.result(let line, isError: false)) = await call("loudness", ["package": package.path]) else {
            Issue.record("a read under a dialog got no value")
            return
        }
        #expect(line.hasPrefix("c1"), "\(line)")

        #expect(studio.session == before, "an edit changed the session under the dialog")
        #expect(model.markerDraft == draft, "a call saved the typed name")
        #expect(await addMarker("m1", to: other) == .reply(.result(text: "m1", isError: false)))
        model.markerDraft = nil
        model.exportStep = nil
        model.alert = nil
        model.unusedFiles = nil
        await until("the dialog goes") { window.attachedSheet == nil }
        #expect(await addMarker("m1", to: package) == .reply(.result(text: "m1", isError: false)))
        await model.close()
        await second.close()
    }

    /// An export has its own copy of the session, so an edit runs under its progress sheet. An alert in
    /// that time is a dialog, and the edit is refused.
    @Test func anEditDuringAnExportRuns() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let (model, studio, window, _) = try await openLanes(app, package)
        let hold = Gate()
        defer { hold.open() }
        studio.environment.exportChunk = { hold.waitOnce() }
        app.agents.start()
        defer { app.agents.stop() }
        let source = try #require(model.source(of: .session, in: studio))
        let target = ExportTarget(
            url: folder.url.appending(path: "mix.wav"), options: ExportWindowTests.options, confirmed: nil)
        let export = Task { await model.run(source, target, studio) }
        await until("the progress sheet shows") { window.attachedSheet != nil }

        #expect(await addMarker("m1", to: package) == .reply(.result(text: "m1", isError: false)))
        model.alert = .error(.busy)
        #expect(
            await addMarker("m2", to: package) == .reply(.result(text: dialogText(package), isError: true)))

        #expect(studio.exportProgress != nil, "the export ended before the calls")
        #expect(Set(studio.session.markers.keys) == ["m1"])
        model.alert = nil
        hold.open()
        await export.value
        await model.close()
    }

    /// File > Export fixes its range before the media check, so an edit in that check could cut the end
    /// of the file: the agent reads that an export runs.
    @Test func anEditDuringTheMediaCheckIsRefused() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let (model, studio, _, _) = try await openLanes(app, package)
        app.chooseExport = { _, _, _, _, _, _, done in done(nil) }
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.beforeMediaCheck = { await gate.wait() }
        app.agents.start()
        defer { app.agents.stop() }
        let export = Task { await model.export(.session) }
        await gate.entered()

        let refused = await addMarker("m1", to: package)

        let text = "\(package.path) is busy in Dirigible: an export runs in its window. Try again later."
        #expect(refused == .reply(.result(text: text, isError: true)))
        #expect(studio.session.markers.isEmpty && model.exportStep == .checking)
        gate.open()
        await export.value
        #expect(await addMarker("m1", to: package) == .reply(.result(text: "m1", isError: false)))
        await model.close()
    }

    /// An agent export whose window closed, or whose app began a Quit, during the media check does not
    /// start.
    @Test(arguments: [false, true]) func anExportDoesNotStartAfterItsWindowClosed(quit: Bool) async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let (model, studio, _, _) = try await openLanes(app, package)
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.beforeMediaCheck = { await gate.wait() }
        app.agents.start()
        defer { app.agents.stop() }
        let out = folder.url.appending(path: "mix.wav")
        async let reply = call("export", ["package": package.path, "out": out.path])
        await gate.entered()

        if quit { app.beginQuit() } else { await model.close() }
        gate.open()

        let cause = quit ? "Dirigible quits" : "its window closes"
        let text = "\(package.path) is busy in Dirigible: \(cause). Try again later."
        #expect(await reply == .reply(.result(text: text, isError: true)))
        #expect(!FileManager.default.fileExists(atPath: out.path), "the export ran")
        if quit {
            app.cancelQuit()
            await model.close()
        }
    }
}
