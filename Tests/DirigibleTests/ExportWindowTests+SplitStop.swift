import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-28-chapter-export-files, C15: the progress sheet text and the stops of a set. The set
/// of three files is held once in part 2.
extension ExportWindowTests {
    func heldSet() async throws -> (SessionWindow, Studio, NSWindow, Gate, Task<Void, Never>) {
        let (model, studio, nsWindow) = try await window()
        try threeChapters(studio)
        let (hold, parts) = (Gate(), folder.url)
        studio.environment.exportChunk = { hold.waitOnce(when: hasItem(in: parts, prefix: ".Ep-02")) }
        let (source, target) = (try #require(model.source(of: .session, in: studio)), setTarget())
        let split = try #require(target.split)
        let task = Task { await model.runSet(source, target.options, split, studio) }
        await until("the set holds in part 2") { hold.isHeld }
        await until("the progress hop names part 2") { studio.exportFile?.number == 2 }
        return (model, studio, nsWindow, hold, task)
    }

    @Test func cancelInTheSheetShowsTheCountBanner() async throws {
        let (model, studio, nsWindow, hold, task) = try await heldSet()
        defer { hold.open() }
        let sheet = try #require(nsWindow.attachedSheet)
        try #require(sheetButton(cancel: true, in: sheet)).performClick(nil)
        hold.open()
        await task.value

        #expect(model.alert == nil, "a stop shows no alert")
        #expect(ChromeState.reportBanners(model, studio) == [.exportSetStopped(written: 1, count: 3)])
        #expect(try setFiles() == ["Ep-01-Intro.wav"])
        #expect(try temporaryFiles() == [])
        await model.close()
    }
}
