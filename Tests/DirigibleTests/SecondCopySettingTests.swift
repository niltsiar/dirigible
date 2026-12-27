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
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }

    init() throws { folder = try TemporaryFolder() }

    func app() -> AppDelegate { AppDelegate(recordings: nil, defaults: defaults) }

    func copies(_ name: String = "Copies") throws -> URL {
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

    /// An `isFolder` that counts its calls and answers `answer`.
    private func counting(_ app: AppDelegate, answer: Bool = true) -> OSAllocatedUnfairLock<Int> {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        app.isFolder = { _ in
            calls.withLock { $0 += 1 }
            return answer
        }
        return calls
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

    @Test func aWindowOpenedAfterTheChoiceGetsTheFolder() async throws {
        let app = app()
        let copies = try copies()
        app.setSecondCopyFolder(copies)

        let window = await app.open(try folder.package("a"))

        #expect(try await studio(window).secondCopyFolder == copies)
        await window.close()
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
}
