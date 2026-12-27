import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// File > Remove Unused Files… (decision 0047, criterion C13 of run
/// 2026-10-12-remove-unused-files). The package has track t1 with a clip of f1 and a stray WAV
/// with a UUID name. A test that moves the file removes only the Trash URL of its report. The menu
/// item and the sheet on the screen are a manual check (run.md).
@Suite(.serialized) @MainActor struct RemoveUnusedFilesWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let stray = "stray-\(UUID().uuidString).wav"

    init() throws { folder = try TemporaryFolder() }

    /// A key window of the package; with `stray`, the stray WAV is in `Clips/`.
    func window(stray: Bool = true) async throws -> (SessionWindow, Studio, NSWindow) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        if stray { try Data(count: 64).write(to: package.appending(path: "Clips/\(self.stray)")) }
        let (model, studio, window, _) = try await openLanes(app, package)
        return (model, studio, window)
    }

    func strayExists(_ studio: Studio) -> Bool {
        FileManager.default.fileExists(atPath: studio.url.appending(path: "Clips/\(stray)").path)
    }

    /// Opens the sheet and returns it.
    func sheet(_ model: SessionWindow, _ window: NSWindow) async throws -> NSWindow {
        model.removeUnusedFiles()
        await until("the sheet shows") { model.unusedFiles != nil && window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        return sheet
    }

    func buttons(_ view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
    }

    func press(_ characters: String, code: UInt16, in sheet: NSWindow) {
        let event = key(.keyDown, characters, code: code, in: sheet)
        if !sheet.performKeyEquivalent(with: event) { sheet.sendEvent(event) }
    }

    /// C13 negative: Escape cancels and moves nothing.
    @Test func cancelMovesNothing() async throws {
        let (model, studio, window) = try await window()
        let sheet = try await sheet(model, window)
        let xml = try Data(contentsOf: studio.url.appending(path: "session.xml"))

        press("\u{1b}", code: 53, in: sheet)

        await until("Escape closes the sheet") { model.unusedFiles == nil && window.attachedSheet == nil }
        #expect(strayExists(studio) && model.pruneReport == nil)
        #expect(try Data(contentsOf: studio.url.appending(path: "session.xml")) == xml)
        await model.close()
    }
}
