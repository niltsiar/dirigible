import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The `session` lines of the close of a session window (decision 0059): the trigger, the cancel at
/// the failed-save question, and the end with the state of the save.
@MainActor struct SessionCloseLogTests {
    let folder: TemporaryFolder
    let app: AppDelegate
    var logs: URL { folder.url.appending(path: "logs") }

    init() throws {
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, logFolder: folder.url.appending(path: "logs"))
        app.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
    }

    struct Line {
        let event: String
        let fields: [(key: String, value: String)]
        var keys: [String] { fields.map(\.key) }
        func value(_ key: String) -> String? { fields.first { $0.key == key }?.value }
    }

    /// The `session` lines of the journal, in order.
    func sessionLines() throws -> [Line] {
        app.log.drain()
        let names = try FileManager.default.contentsOfDirectory(atPath: logs.path).filter { $0.hasSuffix(".tsv") }
        let file = logs.appending(path: try #require(names.first, "the journal file"))
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        return text.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 6, columns[4] == "session" else { return nil }
            let fields = columns.dropFirst(6).map { column -> (key: String, value: String) in
                let parts = column.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return (String(parts[0]), parts.count > 1 ? String(parts[1]) : "")
            }
            return Line(event: columns[5], fields: fields)
        }
    }

    /// AppKit asks the delegate of the window, so the test calls the same witness.
    func requestClose(_ window: SessionWindow) throws {
        let nsWindow = try #require(window.window)
        let delegate = try #require(nsWindow.delegate, "the window has a delegate")
        let shouldClose = try #require(delegate.windowShouldClose, "the window delegate has a close witness")
        #expect(shouldClose(nsWindow) == false)
    }

    @Test func aCloseWritesItsBeginAndItsEnd() async throws {
        let window = await app.open(try folder.package("a"))
        #expect(await window.opened())
        let number = try #require(window.window).windowNumber

        try requestClose(window)
        await until("the window closes") { app.windows.isEmpty }

        let lines = try sessionLines()
        #expect(lines.map(\.event) == ["close-begin", "close-end"], "lines: \(lines.map(\.event))")
        #expect(lines.first?.keys == ["window", "via"] && lines.first?.value("via") == "other")
        #expect(lines.last?.keys == ["window", "save", "ms"] && lines.last?.value("save") == "ok")
        #expect(lines.map { $0.value("window") } == ["\(number)", "\(number)"])
    }

    @Test func theCloseTriggerNamesTheClickTheKeyOrNone() throws {
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let commandW = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))

        let (up, down, right) = (try mouse(.leftMouseUp), try mouse(.leftMouseDown), try mouse(.rightMouseUp))
        #expect(CloseTrigger(nil) == .other)
        #expect(CloseTrigger(up) == .pointer && CloseTrigger(down) == .pointer)
        #expect(CloseTrigger(commandW) == .key)
        #expect(CloseTrigger(right) == .other)
    }

    @Test func aFailedSaveCloseWritesCancelThenAFailedEnd() async throws {
        let window = await app.open(try folder.package("failing"))
        let studio = try #require(await window.opened() ? window.studio : nil)
        studio.environment.saveSession = { _, _ throws(SessionFileError) in throw .writeFailed(step: "test", errno: EIO)
        }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.addTrack("t1", name: "Host", layout: .mono) }

        try requestClose(window)
        await until("the close asks") { window.alert == .confirmUnsavedClose }
        window.cancelUnsavedClose()
        await window.close()
        #expect(window.alert == .confirmUnsavedClose)
        window.closeAnyway()

        let lines = try sessionLines()
        #expect(
            lines.map(\.event) == ["close-begin", "close-cancel", "close-begin", "close-end"],
            "lines: \(lines.map(\.event))")
        #expect(lines.count == 4 && lines[1].keys == ["window", "ms"] && lines[3].value("save") == "failed")
    }

    @Test func aFailedOpenCloseWritesANoneEnd() async throws {
        let window = await app.open(folder.url.appending(path: "missing.dirigible"))
        await until("the open fails") { if case .failed = window.phase { true } else { false } }

        await window.close()

        let lines = try sessionLines()
        #expect(lines.map(\.event) == ["close-begin", "close-end"], "lines: \(lines.map(\.event))")
        #expect(lines.last?.value("save") == "none")
    }

    /// The question of a close during a take ends with Cancel, which calls nothing: the request leaves
    /// no begin line with no end line.
    @Test func aTakeCloseQuestionThatIsCancelledWritesNoLine() async throws {
        let window = await app.open(try folder.package("taking"))
        let studio = try #require(await window.opened() ? window.studio : nil)
        studio.transport = .recording(take: 1)

        try requestClose(window)

        #expect(window.alert == .confirmStopAndClose)
        #expect(try sessionLines().isEmpty)
        if case .open = window.phase {} else { Issue.record("the phase is \(window.phase)") }
        studio.transport = .idle
        await window.close()
    }

    /// The trigger of the request goes to `close-begin` also when the Close Recording alert comes
    /// between the request and the close.
    @Test func aTakeCloseKeepsTheTriggerOfItsRequest() async throws {
        let window = await app.open(try folder.package("taking-pointer"))
        let studio = try #require(await window.opened() ? window.studio : nil)
        studio.transport = .recording(take: 1)

        window.requestClose(via: .pointer)
        #expect(window.alert == .confirmStopAndClose)
        studio.transport = .idle
        await window.confirmStopAndClose()

        let lines = try sessionLines()
        #expect(lines.map(\.event) == ["close-begin", "close-end"], "lines: \(lines.map(\.event))")
        #expect(lines.first?.value("via") == "pointer")
    }

    @Test func aCloseWithNoTakeWritesTheTriggerOfItsRequest() async throws {
        let window = await app.open(try folder.package("key"))
        #expect(await window.opened())

        window.requestClose(via: .key)
        await until("the window closes") { app.windows.isEmpty }

        #expect(try sessionLines().first?.value("via") == "key")
    }

    /// A refused episode field stops the close: the window stays open and the journal has no line.
    @Test func aRefusedEpisodeStopsTheCloseWithNoLine() async throws {
        let window = await app.open(try folder.package("refused"))
        #expect(await window.opened())
        window.showEpisodeInfo()
        window.typeEpisode("ftp://a.b", in: .feedURL)
        window.commitEpisode()
        #expect(window.episodeDraft?.refused == true)

        await window.close()

        #expect(window.episodeDraft?.refused == true, "the close kept the refused draft")
        #expect(try sessionLines().isEmpty)
        if case .open = window.phase {} else { Issue.record("the phase is \(window.phase)") }
        window.episodeDraft = nil
        await window.close()
    }
}
