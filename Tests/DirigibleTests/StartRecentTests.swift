import AppKit
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The recent list, the focus, and Return in the start window (decision 0027). An extension of
/// `StartWindowTests`, so these tests run serialized with the other start windows.
extension StartWindowTests {
    var missing: URL { folder.url.appending(path: "missing.dirigible") }

    /// Code gate 1, item 2: a move that the registry follows puts the new path in place of the
    /// old path in the recent list and the preference, in the same order and with no second row.
    @Test func aMoveReplacesThePathInTheRecentList() async throws {
        let defaults = preferences.defaults
        let app = AppDelegate(recordings: nil, defaults: defaults)
        let (old, other) = (try folder.package("old"), try folder.package("other"))
        await app.open(other)
        let window = await app.open(old)
        let studio = try #require(await window.opened() ? window.studio : nil)
        let new = folder.url.appending(path: "new.dirigible")
        try FileManager.default.moveItem(at: old, to: new)
        let moved = packageIdentity(new)
        // A stale row of another session at the new path.
        app.recent.append(moved)

        try studio.edit(ripple: false) { s throws(SessionError) in try s.addTrack("t1", name: "Host", layout: .mono) }
        await studio.settle()
        await until("the registry follows the move") { app.windows[moved] === window }

        let expected = [moved.path, packageIdentity(other).path]
        #expect(app.recent.map(\.path) == expected, "the recent list has the new path in place of the old path")
        #expect(defaults.stringArray(forKey: "recent.sessions") == expected, "the preference has the new path")
        await closeAll(app)
    }

    /// Code gate 1, item 3: File > Open Recent > Clear Menu empties the recent list, the
    /// preference, and the rows of a start window that shows.
    @Test func clearMenuEmptiesTheRecentList() async throws {
        let defaults = preferences.defaults
        let app = AppDelegate(recordings: nil, defaults: defaults, defaultFolder: sessions)
        await app.open(try folder.package("a"))
        app.showStart()
        let model = try #require(app.start?.model)
        await model.rowsTask?.value
        #expect(model.rows.count == 1)

        app.clearRecent()
        await model.rowsTask?.value

        #expect(app.recent.isEmpty, "Clear Menu empties the recent list")
        #expect(defaults.stringArray(forKey: "recent.sessions") == [], "Clear Menu empties the preference")
        #expect(model.rows.isEmpty, "Clear Menu empties the rows of the start window")
        await closeAll(app)
    }

    /// Criterion C22 (plan gate, item 1): a rows result after a user edit keeps the focus and the
    /// text.
    @Test func aUserActKeepsTheFocus() async throws {
        let a = try folder.package("a")
        app.recent = [a]
        app.showStart()
        let model = try #require(app.start?.model)

        model.edit("typed")
        await model.rowsTask?.value

        #expect(model.rows.count == 1)
        #expect(model.focus == .name, "a result after a user act keeps the focus")
        #expect(model.name == "typed")
        await closeAll(app)
    }

    /// Criterion C13: Return acts on the control with the focus. In the name field it creates the
    /// session; in the list it opens the selected session and makes no package.
    @Test(arguments: [StartField.name, .list])
    func returnOpensTheSelectionOrCreates(focus: StartField) async throws {
        let a = try folder.package("a")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        app.recent = [a]
        app.showStart()
        let model = try #require(app.start?.model)
        let window = try #require(app.start?.window)
        await model.rowsTask?.value
        await model.scanTask?.value
        if focus == .name {
            app.newSession()
            model.edit("typed")
            await until("the name field has the focus") { nameEditor(in: window) != nil }
        } else {
            await until("the list has the focus") {
                window.contentView?.layoutSubtreeIfNeeded()
                return window.firstResponder is NSTableView
            }
        }

        let down = key(.keyDown, "\r", code: 36, in: window)
        if !window.performKeyEquivalent(with: down) { window.sendEvent(down) }
        window.sendEvent(key(.keyUp, "\r", code: 36, in: window))

        if focus == .name {
            await until("Return in the name field creates the session") { app.windows.count == 1 }
            #expect(FileManager.default.fileExists(atPath: sessions.appending(path: "typed.dirigible").path))
        } else {
            await until("Return in the list opens the selection") { app.windows[packageIdentity(a)] != nil }
            let made = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
            #expect(made.isEmpty, "Return in the list makes no package")
        }
        #expect(app.start == nil)
        await closeAll(app)
    }
}
