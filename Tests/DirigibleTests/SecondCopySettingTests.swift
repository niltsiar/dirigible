import AppKit
import Foundation
import SwiftUI
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criterion C10 (run 2026-12-05-second-disk-copy): the second-copy folder is one app preference. Each
/// open window gets it at once, and a window opened later reads it.
@MainActor struct SecondCopySettingTests {
    let folder: TemporaryFolder
    let defaults: UserDefaults

    init() throws {
        folder = try TemporaryFolder()
        defaults = try #require(UserDefaults(suiteName: "second-copy-\(UUID().uuidString)"))
    }

    private func app() -> AppDelegate { AppDelegate(recordings: nil, defaults: defaults) }

    private func copies(_ name: String = "Copies") throws -> URL {
        let url = folder.url.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func studio(_ window: SessionWindow) async throws -> Studio {
        try #require(await window.opened() ? window.studio : nil)
    }

    /// The titles of the selected item of each pop-up of the Settings window of `app`.
    private func selectedTitles(of app: AppDelegate) throws -> [String] {
        try selectedTitles(in: settingsWindow(of: app))
    }

    private func settingsWindow(of app: AppDelegate) -> NSWindow {
        let view = SettingsView(defaults: nil, domain: nil, app: app)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func selectedTitles(in window: NSWindow) throws -> [String] {
        window.contentView?.layoutSubtreeIfNeeded()
        func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }
        let content = try #require(window.contentView)
        return all(content).compactMap { ($0 as? NSPopUpButton)?.titleOfSelectedItem }
    }

    /// An `exists` that counts its calls and answers `answer`.
    private func counting(_ app: AppDelegate, answer: Bool = true) -> OSAllocatedUnfairLock<Int> {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        app.exists = { _ in
            calls.withLock { $0 += 1 }
            return answer
        }
        return calls
    }

    /// An `exists` that counts its calls, answers true, and holds its first call until the test signals
    /// `release`, as a hung disk does. The test signals `release` in a `defer`.
    private func holdingFirstCall(
        _ app: AppDelegate
    ) -> (calls: OSAllocatedUnfairLock<Int>, release: DispatchSemaphore) {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let release = DispatchSemaphore(value: 0)
        app.exists = { _ in
            let number = calls.withLock { count -> Int in
                count += 1
                return count
            }
            if number == 1 { release.wait() }
            return true
        }
        return (calls, release)
    }

    @Test func noStoredValueIsOff() async throws {
        let app = app()
        #expect(app.secondCopyFolder == nil)
        #expect(defaults.object(forKey: AppDelegate.secondCopyKey) == nil)
        let window = await app.open(try folder.package("a"))
        #expect(try await studio(window).secondCopyFolder == nil)
        #expect(try selectedTitles(of: app).contains(L10n.secondCopyOff.rawValue))
        await window.close()
    }

    /// Each open window gets the folder, not only the key window.
    @Test func aChosenFolderReachesEachWindow() async throws {
        let app = app()
        let (first, second) = (await app.open(try folder.package("a")), await app.open(try folder.package("b")))
        let (one, two) = (try await studio(first), try await studio(second))
        app.key = first
        let copies = try copies()

        app.setSecondCopyFolder(copies)

        #expect(one.secondCopyFolder == copies && two.secondCopyFolder == copies)
        #expect(defaults.string(forKey: AppDelegate.secondCopyKey) == copies.path)
        for window in [first, second] { await window.close() }
    }

    @Test func offAfterAFolderRemovesTheKeyAndClearsEachWindow() async throws {
        let app = app()
        let (first, second) = (await app.open(try folder.package("a")), await app.open(try folder.package("b")))
        let (one, two) = (try await studio(first), try await studio(second))
        app.setSecondCopyFolder(try copies())

        app.setSecondCopyFolder(nil)

        #expect(one.secondCopyFolder == nil && two.secondCopyFolder == nil)
        #expect(app.secondCopyFolder == nil)
        #expect(defaults.object(forKey: AppDelegate.secondCopyKey) == nil)
        for window in [first, second] { await window.close() }
    }

    @Test func aWindowOpenedAfterTheChoiceGetsTheFolder() async throws {
        let app = app()
        let copies = try copies()
        app.setSecondCopyFolder(copies)

        let window = await app.open(try folder.package("a"))

        #expect(try await studio(window).secondCopyFolder == copies)
        await window.close()
    }

    @Test func aNewAppDelegateReadsTheStoredPath() throws {
        let copies = try copies()
        app().setSecondCopyFolder(copies)

        #expect(app().secondCopyFolder == copies)
    }

    /// C3 case c: a stored folder that is gone reads "(not available)" with its own help line, and the
    /// stored path stays.
    @Test func aMissingFolderShowsNotAvailableAndItsHelp() async throws {
        let gone = folder.url.appending(path: "Backup Disk", directoryHint: .isDirectory)
        defaults.set(gone.path, forKey: AppDelegate.secondCopyKey)
        let app = app()

        try await HeaderStateLineTests().withStrings("en") {
            await app.refreshSecondCopyFolderState()

            let state = app.secondCopyFolderState
            #expect(state == .missing(gone))
            #expect(state.itemTitle == "Backup Disk (not available)")
            #expect(state.help == .secondCopyHelpMissing)
            #expect(
                state.help.text == "Takes aren't copied until this folder is available again or you choose it again.")
            #expect(state.showsHelp)
        }
        #expect(defaults.string(forKey: AppDelegate.secondCopyKey) == gone.path)
    }

    /// An absolute path only, as for the recent list: a relative or a non-text value reads as Off.
    @Test(arguments: ["Copies", ""])
    func aStoredTextThatIsNoAbsolutePathReadsAsOff(stored: String) {
        defaults.set(stored, forKey: AppDelegate.secondCopyKey)

        #expect(app().secondCopyFolder == nil)
    }

    @Test func aStoredValueThatIsNoTextReadsAsOff() {
        defaults.set(7, forKey: AppDelegate.secondCopyKey)

        #expect(app().secondCopyFolder == nil)
    }

    /// The disk can be away at launch: the pop-up shows the name until the check returns, then the
    /// "(not available)" item. The take then warns (C5a).
    @Test func aStoredFolderThatDoesNotExistKeepsItsName() async throws {
        let gone = folder.url.appending(path: "Backup Disk", directoryHint: .isDirectory)
        defaults.set(gone.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let window = settingsWindow(of: app)

        try await HeaderStateLineTests().withStrings("en") {
            #expect(app.secondCopyFolder == gone)
            let before = try selectedTitles(in: window)
            #expect(before.contains("Backup Disk"))

            await app.refreshSecondCopyFolderState()

            await until("the pop-up shows the folder as not available") {
                (try? selectedTitles(in: window))?.contains("Backup Disk (not available)") == true
            }
        }
    }

    /// C3 case a: Off has its own help line, and no check runs.
    @Test func offHasItsHelpAndChecksNothing() async throws {
        let app = app()
        let calls = counting(app)

        await app.refreshSecondCopyFolderState()

        #expect(app.secondCopyFolderState == .off)
        #expect(app.secondCopyFolderState.help == .secondCopyHelpOff)
        #expect(app.secondCopyFolderState.showsHelp)
        #expect(calls.withLock { $0 } == 0)
    }

    /// C3 case b: a folder that is there keeps the first help line.
    @Test func aFolderThatIsThereShowsItsNameAndHelp() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()

        await app.refreshSecondCopyFolderState()

        let state = app.secondCopyFolderState
        #expect(state == .there(copies))
        #expect(state.itemTitle == "Backup Disk")
        #expect(state.help == .secondCopyHelp)
        #expect(state.showsHelp)
    }

    /// C3 case d: Settings shows the state of its open. The close forgets it, and the next open checks
    /// the folder again.
    @Test func theCloseOfSettingsMakesTheNextOpenCheckAgain() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
        try FileManager.default.removeItem(at: copies)
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies), "the open Settings keeps the state of its open")

        app.forgetSecondCopyFolderAnswer()

        #expect(app.secondCopyFolderState == .checking(copies))
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .missing(copies))
    }

    /// C3 case e: a new folder starts at `checking`, then shows as there.
    @Test func chooseFolderAfterAMissingFolderChecksTheNewOne() async throws {
        let gone = folder.url.appending(path: "Gone", directoryHint: .isDirectory)
        defaults.set(gone.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .missing(gone))
        let copies = try copies()
        app.chooseSecondCopy = { done in done(copies) }

        app.chooseSecondCopyFolder()

        #expect(app.secondCopyFolderState == .checking(copies))
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
    }

    /// C3 case f: Off after a missing folder is Off, and the key is gone.
    @Test func offAfterAMissingFolderIsOffAndClearsTheKey() async throws {
        let gone = folder.url.appending(path: "Gone", directoryHint: .isDirectory)
        defaults.set(gone.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .missing(gone))

        app.setSecondCopyFolder(nil)

        #expect(app.secondCopyFolderState == .off)
        #expect(defaults.object(forKey: AppDelegate.secondCopyKey) == nil)
    }

    /// A folder that was missing, then Off, then chosen again is checked again, not read from the old
    /// answer.
    @Test func theSameFolderAfterOffChecksAgain() async throws {
        let copies = try copies("Backup Disk")
        let app = app()
        app.exists = { _ in false }
        app.setSecondCopyFolder(copies)
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .missing(copies))
        app.setSecondCopyFolder(nil)
        app.exists = { _ in true }

        app.setSecondCopyFolder(copies)

        #expect(app.secondCopyFolderState == .checking(copies))
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
    }

    /// C3 case g: before a check returns, the name shows, the help line is hidden, and no check ran.
    @Test func aStoredFolderIsCheckingBeforeTheFirstCheck() throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let calls = counting(app)

        let state = app.secondCopyFolderState

        #expect(state == .checking(copies))
        #expect(state.itemTitle == "Backup Disk")
        #expect(!state.showsHelp)
        #expect(calls.withLock { $0 } == 0)
    }

    /// C3 case h: a refresh while a check holds joins it. `exists` runs once, and both refreshes end
    /// with the same state. The first call of `exists` holds, as a hung disk does.
    @Test func aRefreshWhileACheckHoldsJoinsIt() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let first = Task { await app.refreshSecondCopyFolderState() }
        let second = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside exists") { calls.withLock { $0 } == 1 }
        #expect(app.secondCopyFolderState == .checking(copies), "the state stays checking while the check holds")

        release.signal()
        await first.value
        await second.value

        #expect(calls.withLock { $0 } == 1)
        #expect(app.secondCopyFolderState == .there(copies))
    }

    /// A check that returns after the close of Settings does not give the next open an answer.
    @Test func aCheckThatReturnsAfterTheCloseLeavesTheNextOpenAtChecking() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let open = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside exists") { calls.withLock { $0 } == 1 }

        open.cancel()
        app.forgetSecondCopyFolderAnswer()
        release.signal()
        await open.value

        #expect(app.secondCopyFolderState == .checking(copies))
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
        #expect(calls.withLock { $0 } == 2)
    }

    @Test func theChoosePanelSetsTheFolderAndACancelChangesNothing() async throws {
        let app = app()
        let window = await app.open(try folder.package("a"))
        let studio = try await studio(window)
        let copies = try copies()
        app.chooseSecondCopy = { done in done(copies) }
        app.chooseSecondCopyFolder()
        #expect(app.secondCopyFolder == copies && studio.secondCopyFolder == copies)

        app.chooseSecondCopy = { done in done(nil) }
        app.chooseSecondCopyFolder()

        #expect(app.secondCopyFolder == copies && studio.secondCopyFolder == copies)
        #expect(defaults.string(forKey: AppDelegate.secondCopyKey) == copies.path)
        await window.close()
    }

    /// The panel of Choose Folder... says what the folder is for, takes folders only, and can make one.
    @Test func theFolderPanelSaysWhatTheFolderIsFor() async throws {
        try await HeaderStateLineTests().withStrings("en") {
            let panel = AppDelegate.secondCopyPanel()

            #expect(panel.message == "Choose a folder on another disk for the second copy of each take.")
            #expect(panel.prompt == "Choose")
            #expect(panel.canChooseDirectories && !panel.canChooseFiles && panel.canCreateDirectories)
        }
    }
}
