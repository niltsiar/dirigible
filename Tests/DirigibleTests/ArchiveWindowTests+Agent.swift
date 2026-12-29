import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleMCP

/// An agent call on an archived window runs after its own unarchive (decision 0072), while the progress
/// sheet of that unarchive still goes away.
extension ArchiveWindowTests {
    /// Sends `tool` to an archived window and holds the unarchive until the progress sheet shows.
    func callOnAnArchivedWindow(_ tool: String, _ arguments: [String: any Sendable]) async throws
        -> (AgentBridge.Outcome, SessionWindow, Studio)
    {
        let (model, studio, window) = try await window(archived: true)
        let hold = Gate()
        defer { hold.open() }
        studio.environment.archiveBlock = { hold.waitOnce() }
        app.agents.start()
        let arguments = arguments.merging(["package": studio.url.path]) { first, _ in first }
        let socket = socketFolder.socket
        async let reply = agentCall(tool, arguments, on: socket)
        await until("the progress sheet shows") { hold.isHeld && window.attachedSheet != nil }
        hold.open()
        return (await reply, model, studio)
    }

    @Test func anExportOnAnArchivedWindowRuns() async throws {
        let out = folder.url.appending(path: "mix.wav")

        let (reply, model, studio) = try await callOnAnArchivedWindow("export", ["out": out.path])

        #expect(reply == .reply(.result(text: "OK", isError: false)), "\(reply)")
        #expect(FileManager.default.fileExists(atPath: out.path) && !studio.isArchived)
        app.agents.stop()
        await model.close()
    }

    @Test func anEditOnAnArchivedWindowRuns() async throws {
        let (reply, model, studio) = try await callOnAnArchivedWindow(
            "marker_set", ["id": "m1", "name": "Intro", "at": 4_800])

        #expect(reply == .reply(.result(text: "m1", isError: false)), "\(reply)")
        #expect(studio.session.markers.count == 1 && !studio.isArchived)
        app.agents.stop()
        await model.close()
    }

    /// `record` unarchives before the consent sheet, so one click gives the take. The sheet opens while the
    /// progress sheet still goes away.
    @Test func anArchivedSessionUnarchivesBeforeTheSheet() async throws {
        let (model, studio, window) = try await window(archived: false)
        studio.environment = CountingHAL().environment
        let track = try #require(studio.session.tracks.first?.id)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(.device(uid: "duo", channels: .mono(1)), track: track)
        }
        _ = try await studio.archive { _ in }
        model.attention = ConsentAttention(isActive: { true }, request: { 0 }, cancel: { _ in })
        model.notice = AgentTakeNotice(authorize: {}, post: { _, _, _, _ in }, remove: { _ in })
        model.agentRecord.clickDelay = .zero
        let hold = Gate()
        defer { hold.open() }
        studio.environment.archiveBlock = { hold.waitOnce() }
        app.agents.start()
        defer { app.agents.stop() }
        let socket = socketFolder.socket
        let arguments: [String: any Sendable] = [
            "package": studio.url.path, "arm": [track.rawValue], "seconds": 30, "playhead": 96_000,
        ]
        async let reply = agentCall("record", arguments, on: socket)
        await until("the progress sheet shows") { hold.isHeld && window.attachedSheet != nil }
        #expect(model.consent == nil, "the consent sheet shows on the archived session")

        hold.open()
        await until("the consent sheet shows") {
            model.consent?.phase == .waiting && PassingSheetMark.Kind(window.attachedSheet) == .consent
        }
        let sheet = try #require(window.attachedSheet)
        try #require(sheetButton(cancel: false, in: sheet)).performClick(nil)

        guard case .reply(.result(let text, isError: false)) = await reply else {
            Issue.record("the click gave no take")
            return
        }
        #expect(text.hasPrefix("Take 1 records on "), "\(text)")
        #expect(studio.transport == .recording(take: 1) && model.alert == nil)
        AgentLogWriter.drain()
        let log = try String(contentsOf: studio.url.appending(path: AgentLog.fileName), encoding: .utf8)
        #expect(log.split(separator: "\n").dropFirst(2).count == 1, "\(log)")
        await model.stop()
        await model.close()
    }

    /// Negative control: the question of Archive Session waits for the user, so it refuses the edit.
    @Test func theArchiveQuestionRefusesAnEdit() async throws {
        let (model, studio, window) = try await window(archived: false)
        app.agents.start()
        defer { app.agents.stop() }
        model.toggleArchive()
        await until("the question shows") { window.attachedSheet != nil }

        let reply = await agentCall(
            "marker_set", ["package": studio.url.path, "id": "m1", "name": "Intro", "at": 4_800],
            on: socketFolder.socket)

        let text = AgentBusy.dialog.message(package: studio.url.path)
        #expect(reply == .reply(.result(text: text, isError: true)), "\(reply)")
        #expect(studio.session.markers.isEmpty && window.attachedSheet != nil, "the question still shows")
        try await press(.alertCancel, in: window)
        await model.close()
    }
}
