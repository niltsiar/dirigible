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
        let lines = MicrophoneRequestLogTests.lines(app.log, in: logs)
        try #require(!lines.isEmpty, "the journal file")
        return lines.compactMap { line in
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
