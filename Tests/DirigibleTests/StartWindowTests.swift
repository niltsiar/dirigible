import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The start window and its triggers (decision 0027), with real windows and real packages. It runs
/// serialized, because a start window takes the key window, which is a shared resource.
@Suite(.serialized) @MainActor struct StartWindowTests {
    let folder: TemporaryFolder
    /// The preferences of a test that makes its own app. `app` has none.
    let preferences = TemporaryDefaults()
    let app: AppDelegate

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaultFolder: folder.url.appending(path: "Music/Dirigible"))
    }

    /// Criterion C1.
    @Test func aLaunchWithNoSessionShowsTheStartWindow() async throws {
        await app.openAtLaunch()

        #expect(app.start?.window?.isVisible == true, "the launch with no session shows the start window")
        await closeAll(app)
    }

    /// Criterion C2: the recovered session opens, and the start window does not show.
    @Test func aLaunchWithAListedRecordingShowsNoStartWindow() async throws {
        let listed = try folder.package("listed")
        let list = folder.url.appending(path: "active-recordings.plist")
        try PropertyListEncoder().encode([listed.path]).write(to: list)
        let app = AppDelegate(recordings: ActiveRecordings(file: list), defaultFolder: folder.url)

        await app.openAtLaunch()

        #expect(app.windows.count == 1)
        #expect(app.start == nil, "a recovered session hides the start window")
        await closeAll(app)
    }

    /// Criterion C15: the start window is not a session window, so a plain key goes to the control
    /// with the focus and not to the transport. With no row, the focus is in the name field. With a
    /// recent row, the focus is in the list (C13), and the window class alone keeps the keys there.
    @Test(arguments: [StartField.name, .list])
    func thePlainKeysGoToTheStartWindow(focus: StartField) async throws {
        if focus == .list { app.recent = [try folder.package("a")] }
        app.showStart()
        let model = try #require(app.start?.model)
        let window = try #require(app.start?.window)
        if focus == .name {
            try await waitForStartNameFocus(in: window)
        } else {
            await model.rowsTask?.value
            await model.scanTask?.value
            await until("the list has the focus") {
                window.contentView?.layoutSubtreeIfNeeded()
                return window.firstResponder is NSTableView
            }
        }

        #expect(!takesTransportKeys(window), "the start window takes no transport keys")
        if focus == .name {
            #expect(forwardTypingKey(key(.keyDown, "j", code: 38, in: window), in: window))
            await until("a plain key types into the name field") { model.name.contains("j") }
        } else {
            let keys: [(String, UInt16)] = [(" ", 49), ("j", 38), ("k", 40), ("l", 37)]
            for (text, code) in keys {
                #expect(
                    forwardTypingKey(key(.keyDown, text, code: code, in: window), in: window), "the list gets '\(text)'"
                )
            }
            #expect(window.firstResponder is NSTableView, "the list keeps the focus after the plain keys")
            #expect(app.start != nil, "the plain keys open no row")
        }
        await closeAll(app)
    }

    /// C8 of run ui-polish-release-10: a second Command-N takes the focus back to the name field (decision 0027).
    @Test func aSecondCommandNFocusesTheName() async throws {
        app.newSession()
        let window = try #require(app.start?.window)
        try await waitForStartNameFocus(in: window)
        // A name field of another window takes the one field editor that the SwiftUI text fields share.
        let other = AppDelegate(recordings: nil, defaultFolder: folder.url.appending(path: "Other"))
        other.showStart()
        let thief = try #require(other.start?.window)
        try await waitForStartNameFocus(in: thief)
        try #require(nameEditor(in: window) == nil, "the other window took the focus")
        thief.close()

        app.newSession()

        await until("the second Command-N gives the name field the focus") { nameEditor(in: window) != nil }
        await closeAll(app)
    }

    /// A close by the user drops the start window, and the next show makes a new one.
    @Test func aClosedStartWindowShowsAgain() async throws {
        app.showStart()
        let first = try #require(app.start?.window)

        first.performClose(nil)

        #expect(app.start == nil, "a closed start window is gone")
        app.newSession()
        #expect(app.start?.window?.isVisible == true)
        #expect(app.start?.window !== first)
        await closeAll(app)
    }

    /// Criterion C6 (plan gate, item 7): after the quit decision, the last close shows no start
    /// window. With no session window, `applicationShouldTerminate` returns at once and calls no
    /// reply, so the test runner does not quit.
    @Test func aQuitShowsNoStartWindow() async throws {
        #expect(app.applicationShouldTerminate(NSApp) == .terminateNow)

        await app.open(try folder.package("a")).close()

        #expect(app.start == nil, "no start window shows during a quit")
    }

    /// The SwiftUI buttons. A test runner does not run `NSApp`, so SwiftUI gives no accessibility
    /// children (probe-u2b). Each button is an `NSButton`, and its alignment rect has the height
    /// that VoiceOver reads in the app.
    func buttons(in view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }

    /// Closes the session windows, then the start window that the last close shows.
    func closeAll(_ app: AppDelegate) async {
        for window in app.windows.values { await window.close() }
        app.start?.window?.close()
    }
}
