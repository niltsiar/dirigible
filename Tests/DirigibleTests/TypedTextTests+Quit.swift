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

    enum LateWait: CaseIterable { case copy, nextSettle }

    /// A window takes input after its settle: while Quit waits for a copy, and while the next window settles.
    @Test(arguments: LateWait.allCases) func aQuitSavesWhatComesAfterASettle(_ wait: LateWait) async throws {
        _ = try await open()
        let other = folder.url.appending(path: "Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = try await openLanes(app, try await timelinePackage(in: other, tracks: 2, seconds: 1))
        // Quit settles the windows in this order.
        let windows = Array(app.windows.values)
        let (model, next) = (windows[0], windows[1])
        let (studio, nextStudio) = (try #require(model.studio), try #require(next.studio))
        let url = studio.url
        let (write, nextWrite) = (AsyncGate(), AsyncGate())
        defer {
            write.open()
            nextWrite.open()
        }
        app.copyWaitLimit = waitBound
        var asked = false
        app.confirmWaitForCopy = {
            asked = true
            return true
        }
        var reply: Bool?
        var saved: Session?
        app.replyToTerminate = {
            saved = try? Session(contentsOf: url)
            reply = $0
        }
        switch wait {
        case .copy: app.secondCopyWriters.join()
        case .nextSettle:
            holdFirstSave(nextStudio, nextWrite)
            next.drafts["t1"] = "Next"
        }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit waits after the settle of the window") { wait == .copy ? asked : nextStudio.settling }
        try #require(!studio.settling && reply == nil)

        holdFirstSave(studio, write)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Edited") }
        await write.entered()
        model.drafts["t1"] = "Typed"
        if wait == .copy { app.secondCopyWriters.leave() } else { nextWrite.open() }
        await until("Quit saves the text or replies") { studio.session.track("t1")?.name == "Typed" || reply != nil }
        model.drafts["t1"] = "Last"
        write.open()

        await until("Quit replies") { reply != nil }
        #expect(saved?.track("t1")?.name == "Last" && saved?.track("t2")?.name == "Edited")
        await model.close()
        await next.close()
    }

    /// The first save of `studio` from now waits until `gate` opens.
    private func holdFirstSave(_ studio: Studio, _ gate: AsyncGate) {
        let save = studio.environment.saveSession
        studio.environment.saveSession = { session, lock throws(SessionFileError) in
            await gate.wait()
            return try await save(session, lock)
        }
    }

    @Test func aFailedSaveAfterTheSettleGivesTheQuestion() async throws {
        let (model, studio, _) = try await open()
        app.copyWaitLimit = waitBound
        app.secondCopyWriters.join()
        var asked = false
        app.confirmWaitForCopy = {
            asked = true
            return true
        }
        var questions = 0
        app.confirmQuit = { _, _, _ in
            questions += 1
            return true
        }
        var reply: Bool?
        app.replyToTerminate = { reply = $0 }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit waits for the copy") { asked }
        let save = studio.environment.saveSession
        studio.environment.saveSession = { _, _ throws(SessionFileError) in
            throw .writeFailed(step: "test", errno: EIO)
        }
        model.drafts["t1"] = "Typed"
        app.secondCopyWriters.leave()

        await until("Quit replies") { reply != nil }

        #expect(questions == 1, "Quit does not say that the last text is not saved")
        studio.environment.saveSession = save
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
