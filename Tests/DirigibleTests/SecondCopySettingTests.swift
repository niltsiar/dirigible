import AppKit
import Foundation
import SwiftUI
import Testing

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
        let view = SettingsView(defaults: nil, domain: nil, app: app)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.contentView?.layoutSubtreeIfNeeded()
        func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }
        let content = try #require(window.contentView)
        return all(content).compactMap { ($0 as? NSPopUpButton)?.titleOfSelectedItem }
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

    /// The disk can be away at launch: the pop-up keeps the name, and the take then warns (C5a).
    @Test func aStoredFolderThatDoesNotExistKeepsItsName() throws {
        let gone = folder.url.appending(path: "Backup Disk", directoryHint: .isDirectory)
        defaults.set(gone.path, forKey: AppDelegate.secondCopyKey)

        let app = app()

        #expect(app.secondCopyFolder == gone)
        #expect(try selectedTitles(of: app).contains("Backup Disk"))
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
