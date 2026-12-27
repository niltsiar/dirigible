import AVFoundation
import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// C10, C12, C16, and C20 of run 2026-11-04-flac-archive: the menu item, the keys of the progress
/// sheet, a partial state, and the result banners of a package job.
extension ArchiveWindowTests {
    /// Presses `title` (Archive) in the confirm sheet and returns at once: the progress sheet can take
    /// the sheet slot before a wait for an empty slot reads it.
    func confirm(in window: NSWindow, title: L10n = .alertArchiveConfirm) async throws {
        await until("the confirm sheet shows") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        try #require(buttons(sheet.contentView).first { $0.title == title.text }).performClick(nil)
    }

    /// The report banner with `key` after the job.
    func reportBanner(_ key: String, _ model: SessionWindow, _ studio: Studio) -> WindowBanner? {
        ChromeState.reportBanners(model, studio).first { $0.key == key }
    }

    /// C20: during a take the archive item is off, and the command starts no job.
    @Test func theArchiveItemIsOffDuringATake() async throws {
        let (model, studio, window) = try await window(archived: false)
        #expect(app.canRemoveUnusedFiles, "an idle key window")
        studio.transport = .recording(take: 1)

        #expect(!app.canRemoveUnusedFiles, "a take runs")
        model.toggleArchive()
        await runLoopPass()

        #expect(window.attachedSheet == nil && studio.archiveRun == nil)
        studio.transport = .idle
        #expect(try clipNames(studio) == ["f1.wav"])
        await model.close()
    }

    /// C20: Esc and Command-period in the progress sheet stop the unarchive after the file in hand.
    @Test(arguments: [false, true])
    func aKeyInTheProgressSheetStopsTheJob(commandPeriod: Bool) async throws {
        let (model, studio, window) = try await window(archived: true, second: true)
        let hold = Gate()
        defer { hold.open() }
        studio.environment.archiveBlock = { hold.waitOnce() }
        model.toggleArchive()
        await until("the unarchive holds") { hold.isHeld }
        await until("the progress sheet shows") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        let event =
            commandPeriod
            ? try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: sheet.windowNumber, context: nil, characters: ".", charactersIgnoringModifiers: ".",
                    isARepeat: false, keyCode: 47))
            : key(.keyDown, "\u{1b}", code: 53, in: sheet)

        if !sheet.performKeyEquivalent(with: event) { sheet.sendEvent(event) }
        hold.open()

        await until("the unarchive ends") { studio.archiveRun == nil }
        #expect(studio.isArchived, "the key did not stop the unarchive")
        #expect(try clipNames(studio).filter { $0.hasSuffix(".flac") }.count == 1)
        await model.close()
    }

    /// C20: an archive stopped after one of two files leaves a partial state, and the menu gives
    /// Unarchive Session, which completes it.
    @Test func aStoppedArchiveIsCompletedByTheNextUnarchive() async throws {
        let (model, studio, window) = try await window(archived: false, second: true)
        let hold = Gate()
        defer { hold.open() }
        studio.environment.archiveBlock = { hold.waitOnce() }
        model.toggleArchive()
        try await confirm(in: window)
        await until("the archive holds") { hold.isHeld }
        model.cancelPackageJob()
        hold.open()
        await until("the archive ends") { studio.archiveRun == nil }
        #expect(studio.isArchived && model.archiveMenuTitle == .menuFileUnarchive)
        #expect(try clipNames(studio).filter { $0.hasSuffix(".flac") }.count == 1)

        model.toggleArchive()

        await until("the unarchive ends") { !studio.isArchived && studio.archiveRun == nil }
        #expect(try clipNames(studio) == ["f1.wav", "f2.wav"])
        #expect(try Session(contentsOf: studio.url).archive == nil)
        await model.close()
    }

    /// C10: an unarchive that keeps a damaged FLAC names it in the error banner of the job.
    @Test func anUnarchiveNamesTheDamagedFileInABanner() async throws {
        let (model, studio, _) = try await window(archived: true, second: true)
        let flac = studio.url.appending(path: "Clips/f2.flac")
        let data = try Data(contentsOf: flac)
        try data.prefix(data.count / 2).write(to: flac)

        model.toggleArchive()

        await until("the unarchive ends") { !studio.isArchived && studio.archiveRun == nil }
        let banner = reportBanner("archiveDamaged", model, studio)
        guard case .archiveDamaged(let paths)? = banner else {
            Issue.record("no damaged banner: \(String(describing: banner))")
            return
        }
        #expect(paths.count == 1 && paths.first?.hasPrefix("f2.") == true, "\(paths)")
        #expect(try clipNames(studio) == ["f1.wav", "f2.flac"])
        await model.close()
    }

    /// C16: Archive Session... on a window of the Favorites store of the app shows the store alert
    /// before any sheet, and no file changes.
    @Test func archiveOnTheFavoritesStoreShowsTheStoreAlert() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let app = AppDelegate(recordings: nil, favorites: package)
        let (model, studio, window, _) = try await openLanes(app, package)

        model.toggleArchive()

        await until("the alert or the confirm sheet shows") { model.alert != nil || window.attachedSheet != nil }
        #expect(model.alert == .error(.archive(.favoritesStore)), "\(String(describing: model.alert))")
        if model.alert == nil { try await press(.alertCancel, in: window) }
        #expect(try clipNames(studio) == ["f1.wav"] && !studio.isArchived)
        model.alert = nil
        await model.close()
    }
}
