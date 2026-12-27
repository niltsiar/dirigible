import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Code gate 1 of run 2026-10-28-chapter-export-files: where a set result reaches the user.
extension ExportWindowTests {
    /// Item 1: a set whose media is missing keeps its files and its loudness reports, and the alert names
    /// each part file with faults. A set with no older file and a fault has no done banner.
    @Test func aSetWithFaultsAndNoOlderFilesHasNoDoneBannerAndNamesEachFaultyPart() async throws {
        let (model, studio, _) = try await window(audio: false)
        try threeChapters(studio)

        try await runSet(model, studio, setTarget(options: Self.podcast))

        let parts = ["Ep-01-Intro.wav", "Ep-02-Talk.wav", "Ep-03-Outro.wav"]
        #expect(try setFiles() == parts)
        #expect(model.alert == .exportedSet(media: ["f1.wav"], parts: parts))
        let shown = try #require(model.exportSet, "a set with faults has no result")
        #expect(shown.files.map(\.lastPathComponent) == parts && shown.loudness.count == 3)
        #expect(!ChromeState.reportBanners(model, studio).contains { $0.key == "exportSetDone" })
        await model.close()
    }

    /// Item 2: from the OK of the save panel to the end of the set, no second export can start, also while
    /// the replace sheet shows and while the targets are read off the main actor.
    @Test func noSecondExportStartsFromTheOKOfASplitUntilTheSetEnds() async throws {
        let (model, studio, nsWindow) = try await window()
        try threeChapters(studio)
        try await runSet(model, studio, setTarget())
        let target = setTarget()
        app.chooseExport = { _, _, _, _, _, _, done in
            self.panels.withLock { $0 += 1 }
            done(target)
        }

        await model.export(.session)

        #expect(model.dialogShowing && !model.canExport && !model.isOn(.export), "the OK left Export on")
        let sheet = try await untilReplaceSheet(of: nsWindow)
        #expect(!model.canExport && !model.isOn(.export), "Export is on while the replace sheet shows")
        let panelsBefore = panelCalls
        await model.export(.session)
        #expect(panelCalls == panelsBefore, "a second save panel opened")
        try #require(sheetButtons(sheet).first { $0.title == L10n.alertCancel.text }).performClick(nil)
        await until("the replace sheet goes") { nsWindow.attachedSheet == nil }
        await until("the flow ends") { model.canExport }

        #expect(model.exportStep == nil && studio.exportProgress == nil)
        await model.close()
    }

    /// The files that the title banners name.
    func titleBanners(_ model: SessionWindow, _ studio: Studio) -> [String] {
        ChromeState.reportBanners(model, studio).compactMap {
            if case .titleMissing(let file) = $0 { file } else { nil }
        }
    }

    /// Item 8: each part with a warning has its own banner that names its file.
    @Test func eachChapterWarningNamesThePartFileThatHasIt() async throws {
        let mp3 = ExportOptions(format: .mp3(.k128), layout: .stereo, rate: .session)
        let (model, studio, _) = try await window()
        try addPoint("  ", at: 0, studio)
        try addPoint("Talk", at: 3, studio)
        try addPoint("  ", at: 5, studio)
        try await runSet(model, studio, setTarget(options: mp3))

        let files = try setFiles()
        try #require(files.count == 3)
        #expect(titleBanners(model, studio) == [files[0], files[2]], "one banner for each part with no title tag")
        await model.close()
    }
}
