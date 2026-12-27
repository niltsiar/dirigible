import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-28-chapter-export-files, C15: the Files pop-up of the Export save panel and the set
/// flow of the window. The save panel is a stub that answers a split target in the test folder.
extension ExportWindowTests {
    func addPoint(_ name: String, at seconds: Double, kind: Marker.Kind = .chapter, _ studio: Studio) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMarker(
                Marker(id: MarkerID(), name: name, position: Frames(Int(seconds * 48_000)), kind: kind))
        }
    }

    /// Chapters at 0, 3, and 7 s: the files `Ep-01-Intro`, `Ep-02-Talk`, and `Ep-03-Outro`.
    func threeChapters(_ studio: Studio) throws {
        try addPoint("Intro", at: 0, studio)
        try addPoint("Talk", at: 3, studio)
        try addPoint("Outro", at: 7, studio)
    }

    func setTarget(_ kind: SplitKind = .chapters, options: ExportOptions = ExportWindowTests.options) -> ExportTarget {
        ExportTarget(
            url: folder.url.appending(path: "Ep"), options: options, confirmed: nil,
            split: SplitTarget(kind: kind, folder: folder.url, prefix: "Ep"))
    }

    func file(_ name: String) -> URL { folder.url.appending(path: name) }

    func setFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0.hasPrefix("Ep-") }.sorted()
    }

    /// The set job and its source: the whole session.
    func runSet(_ model: SessionWindow, _ studio: Studio, _ target: ExportTarget) async throws {
        let source = try #require(model.source(of: .session, in: studio))
        await model.runSet(source, target.options, try #require(target.split), studio)
    }

    /// The buttons of the replace sheet, in the order of the sheet.
    func sheetButtons(_ sheet: NSWindow) -> [NSButton] {
        func buttons(_ view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
        }
        sheet.contentView?.layoutSubtreeIfNeeded()
        return sheet.contentView.map(buttons) ?? []
    }

    @Test func aChaptersSplitWritesTheSetInThePanelFolder() async throws {
        let (model, studio, _) = try await window()
        try threeChapters(studio)

        try await runSet(model, studio, setTarget())

        #expect(try setFiles() == ["Ep-01-Intro.wav", "Ep-02-Talk.wav", "Ep-03-Outro.wav"])
        #expect(!FileManager.default.fileExists(atPath: file("Ep.wav").path), "the prefix file stays unwritten")
        #expect(model.alert == nil)
        let written = try setFiles()
        #expect(model.exportSet?.files.map(\.lastPathComponent) == written)
        #expect(try temporaryFiles() == [])
        await model.close()
    }

    /// A plan holds the parts that the panel computed once. It has no session, so a tick of the line
    /// and a read of a count cannot build the parts again.
    @Test func thePlanAnswersFromThePartsThatItHoldsAndHasNoSession() async throws {
        let (model, studio, _) = try await window()
        let none = studio.session.exportParts(
            in: try #require(model.source(of: .session, in: studio)).range, by: .chapters, introTitle: "")
        try threeChapters(studio)
        let source = try #require(model.source(of: .session, in: studio))
        let held = studio.session.exportParts(in: source.range, by: .chapters, introTitle: "")
        let plan = ExportSplitPlan(source: source, chapters: held, markers: none)

        #expect(plan.count(.chapters) == 3 && plan.count(.markers) == 0)
        #expect(plan.title(.chapters) == L10n.panelExportFilesChapters.format(3))
        #expect(plan.help(.markers) == .panelExportFilesNoMarkersSession && plan.help(.chapters) == nil)
        #expect(
            plan.line(.chapters, options: Self.options, prefix: "Ep", pathExtension: "wav")
                == SplitLine(count: 3, first: "Ep-01-Intro.wav", prefixFile: "Ep.wav"))
        #expect(plan.line(.markers, options: Self.options, prefix: "Ep", pathExtension: "wav") == nil)
        await model.close()
    }

    @Test func anExistingPartFileShowsOneReplaceSheet() async throws {
        let (model, studio, nsWindow) = try await window()
        for second in 0..<7 { try addPoint("P\(second)", at: Double(second), studio) }
        try await runSet(model, studio, setTarget())
        // An export writes the same bytes again (decision 0032), so only other bytes show a replace.
        for name in try setFiles() { try Data("old".utf8).write(to: file(name)) }
        let before = try setFiles().map { try Data(contentsOf: file($0)) }
        try #require(before.count == 7)
        let source = try #require(model.source(of: .session, in: studio))
        let (options, split) = (Self.options, try #require(setTarget().split))
        let job = SetJob { await model.runSet(source, options, split, studio) }
        let sheet = try await untilReplaceSheet(of: nsWindow)
        let names = try setFiles()
        let five = names[..<5].joined(separator: ", ")
        let english = try stringsTable("en")
        #expect(L10n.firstNames(names) { english[$0.rawValue] ?? "" } == five + " and 2 more")
        #expect(L10n.firstNames(Array(names[..<5])) == five, "five names have no count")
        // Return is an on-screen check: the sheet is not the key window here.
        let escape = key(.keyDown, "\u{1b}", code: 53, in: sheet)
        if !sheet.performKeyEquivalent(with: escape) { sheet.sendEvent(escape) }
        await until("Esc closes the sheet") { nsWindow.attachedSheet == nil }
        await job.ends()

        #expect(try setFiles().map { try Data(contentsOf: file($0)) } == before, "Esc replaced a file")
        #expect(nsWindow.attachedSheet == nil && studio.exportProgress == nil)
        await model.close()
    }

    @Test func theReplaceSheetListsTheOldFilesOfTheStemAndKeepsThem() async throws {
        let (model, studio, nsWindow) = try await window()
        try threeChapters(studio)
        try await runSet(model, studio, setTarget())
        let old = Data("older set".utf8)
        for name in ["Ep-02-Old.wav", "Ep-05-Outro.wav"] { try old.write(to: file(name)) }
        try Data("old".utf8).write(to: file("Ep-01-Intro.wav"))
        let source = try #require(model.source(of: .session, in: studio))
        let targets = exportPartTargets(
            studio.session, range: source.range, by: .chapters, options: Self.options, folder: folder.url, prefix: "Ep"
        ).targets

        let split = try #require(setTarget().split)
        let set = try #require(
            await model.replacements(source, Self.options, split, targets: targets))
        #expect(set.old.map(\.lastPathComponent) == ["Ep-02-Old.wav", "Ep-05-Outro.wav"])
        #expect(set.names == ["Ep-01-Intro.wav", "Ep-02-Talk.wav", "Ep-03-Outro.wav"])
        let job = SetJob { await model.runSet(source, Self.options, split, studio) }
        let sheet = try await untilReplaceSheet(of: nsWindow)
        try #require(sheetButtons(sheet).first { $0.title == L10n.alertExportReplaceConfirm.text }).performClick(nil)
        await until("Replace closes the sheet") { nsWindow.attachedSheet == nil }
        await job.ends()

        #expect(try Data(contentsOf: file("Ep-01-Intro.wav")) != Data("old".utf8), "Replace did not replace")
        for name in ["Ep-02-Old.wav", "Ep-05-Outro.wav"] { #expect(try Data(contentsOf: file(name)) == old) }
        await model.close()
    }
}
