import AppKit
import DirigibleCore
import Foundation
import Observation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C7: a favorite name that is typed just before Quit is in the store when Quit replies. An edit of the
/// store that does not end holds Quit for `copyWaitLimit` at most.
extension TypedTextTests {
    /// An app with a store of the groups Music and Jingles, read once. A store group has a row only from
    /// the second group.
    func favoritesApp() async throws -> (AppDelegate, FavoritesWriter) {
        let store = folder.url.appending(path: "Favorites.dirigible")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        var session = Session(sampleRate: 48_000)
        try session.addBin("music", named: "Music")
        try session.addBin("jingles", named: "Jingles")
        try session.write(to: store)
        let app = AppDelegate(recordings: nil, defaults: preferences.defaults, favorites: store)
        app.confirmQuit = { _, _, _ in true }
        await app.favorites.reload()
        return (app, try #require(app.favorites.writer))
    }

    /// An edit of the store that changes nothing and holds the queue of `writer` until `hold` opens.
    func holdStore(_ writer: FavoritesWriter, _ hold: Gate) -> Task<Void, Never> {
        Task { _ = await writer.edit(log: .disabled) { _ throws(SessionError) in hold.waitOnce() } }
    }

    @Test func aQuitWaitsForTheFavoriteName() async throws {
        let (app, writer) = try await favoritesApp()
        app.copyWaitLimit = waitBound
        let (model, studio, window) = try await open(in: app)
        model.toggleBins()
        await until("the list shows the groups") {
            model.leadingPane.binsTable?.source?.rows.contains { $0.rename == .favoriteBin("jingles") } == true
        }
        let hold = Gate()
        defer { hold.open() }
        let earlier = holdStore(writer, hold)
        await hold.entered()
        model.beginBinRename(.favoriteBin("jingles"))
        let editor = try await BinsSegmentTests().renameEditor(window)
        editor.insertText("Stings", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        var reply: Bool?
        app.replyToTerminate = { reply = $0 }
        let settledLast = LockedFlag()
        withObservationTracking {
            _ = studio.settling
        } onChange: {
            MainActor.assumeIsolated { settledLast.value = app.favorites.openEdits == 0 }
        }

        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)

        await until("the rename waits for the store") { writer.queued == 2 }
        await runLoopPass()
        #expect(reply == nil, "Quit replied before the store had the name")
        hold.open()
        await until("Quit replies") { reply != nil }
        #expect(reply == true)
        #expect(settledLast.value, "the window settled before the end of the rename")
        #expect(try Session(contentsOf: writer.store).bins.map(\.name) == ["Music", "Stings"])
        await earlier.value
        await model.close()
    }

    /// The window takes input while Quit waits for the store.
    @Test func aQuitSavesWhatComesInTheFavoritesWait() async throws {
        let (app, writer) = try await favoritesApp()
        app.copyWaitLimit = waitBound
        let (model, studio, _) = try await open(in: app)
        let url = studio.url
        let hold = Gate()
        defer { hold.open() }
        let earlier = holdStore(writer, hold)
        await hold.entered()
        model.editFavorites { session throws(SessionError) in try session.renameBin("jingles", to: "Stings") }
        model.drafts["t1"] = "Before"
        var reply: Bool?
        var saved: Session?
        app.replyToTerminate = {
            saved = try? Session(contentsOf: url)
            reply = $0
        }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit saves the first text and waits for the store") {
            studio.session.track("t1")?.name == "Before" && !studio.settling && writer.queued == 2
        }
        try #require(reply == nil, "Quit does not wait for the store")

        model.drafts["t1"] = "Typed"
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Edited") }
        hold.open()

        await until("Quit replies") { reply != nil }
        #expect(saved?.track("t1")?.name == "Typed" && saved?.track("t2")?.name == "Edited")
        await earlier.value
        await model.close()
    }

    /// The window of the edit is closed, so only the edit gives Quit a reason to wait.
    @Test func aQuitGivesUpAFavoriteEditThatDoesNotEnd() async throws {
        let (app, writer) = try await favoritesApp()
        app.copyWaitLimit = .milliseconds(100)
        let (model, _, _) = try await open(in: app)
        let hold = Gate()
        defer { hold.open() }
        let earlier = holdStore(writer, hold)
        await hold.entered()
        await model.close()
        try #require(app.windows.isEmpty, "a window is open")
        var reply: Bool?
        app.replyToTerminate = { reply = $0 }
        // The quit comes in the same turn, before the task of the edit starts.
        model.editFavorites { session throws(SessionError) in try session.renameBin("jingles", to: "Stings") }

        try #require(app.applicationShouldTerminate(NSApp) == .terminateLater, "Quit does not wait for the edit")

        await until("Quit replies") { reply != nil }
        #expect(reply == true && writer.queued == 2, "the edit ended before the reply")
        hold.open()
        await earlier.value
        await until("the edit ends") { app.favorites.openEdits == 0 }
    }
}
