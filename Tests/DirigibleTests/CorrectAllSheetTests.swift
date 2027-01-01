import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The sheet of Correct All, on the words of `CorrectAllButtonTests`.
@Suite(.serialized) @MainActor struct CorrectAllSheetTests {
    let button: CorrectAllButtonTests
    var base: TranscriptCorrectionTests { button.base }
    var find: TranscriptFindTests { base.find }

    init() throws { button = try CorrectAllButtonTests() }

    @MainActor struct Opened {
        let model: SessionWindow
        let studio: Studio
        let window: NSWindow
        let pane: TranscriptTextView
        let sheet: NSWindow
        let list: CorrectAllList

        var texts: [String] { studio.session.words().map(\.text) }
    }

    /// Types "Claude" over "cloud", opens the list with Option-Return, and waits for its rows.
    func open(_ words: [(Double, Double, String)] = CorrectAllButtonTests.words) async throws -> Opened {
        let (model, studio, window, pane) = try await find.open(words)
        let editor = try base.start("cloud", typing: "Claude", model, window, pane)
        await button.counted(model)
        button.pressOptionReturn(editor)
        let sheet = try await button.waitForSheet(window)
        let list = try #require(model.transcriptCorrection?.list)
        await until("the list has its rows") { !list.rows.isEmpty }
        return Opened(model: model, studio: studio, window: window, pane: pane, sheet: sheet, list: list)
    }

    func press(_ characters: String, _ code: UInt16, in sheet: NSWindow) {
        let event = key(.keyDown, characters, code: code, in: sheet)
        if !sheet.performKeyEquivalent(with: event) { sheet.sendEvent(event) }
    }

    @Test func returnCorrectsTheRowsThatAreOn() async throws {
        let open = try await open()
        var said: [String] = []
        open.model.transcriptFind.announce = { said.append($0) }
        open.list.strings = englishText
        open.list.set(open.list.rows[1].id, on: false)
        await until("the default button is on") {
            open.sheet.contentView?.layoutSubtreeIfNeeded()
            return buttons(open.sheet.contentView).contains { $0.keyEquivalent == "\r" && $0.isEnabled }
        }

        press("\r", 36, in: open.sheet)

        #expect(open.texts == ["Claude,", "one", "cloud", "two", "my", "Claude."])
        #expect(open.studio.undoName == .correctAllPlaces && open.model.transcriptCorrection == nil)
        #expect(said == ["Corrected 2 places."])
        await until("the text of the pane takes the focus") {
            open.window.attachedSheet == nil && open.window.firstResponder === open.pane
        }
        open.model.undo()
        #expect(open.texts == CorrectAllButtonTests.words.map(\.2) && !open.studio.canUndo)
        await open.model.close()
    }

    func buttons(_ view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
    }

    @Test func escBringsThePopoverBack() async throws {
        let open = try await open()

        press("\u{1b}", 53, in: open.sheet)

        let editor = try await button.waitForPopover(open.model, open.window)
        #expect(editor.string == "Claude" && open.model.transcriptCorrection?.list == nil)
        #expect(open.texts == CorrectAllButtonTests.words.map(\.2) && !open.studio.canUndo)
        base.press("\r", 36, editor)
        #expect(open.texts == ["Cloud,", "one", "Claude", "two", "my", "cloud."])
        await open.model.close()
    }

    enum Ending: CaseIterable { case save, tab, inspector, quit }

    /// Each of these saves the typed text of the popover, which is for one place.
    @Test(arguments: Ending.allCases) func onlyTheSheetCorrectsAllPlaces(_ ending: Ending) async throws {
        let open = try await open()
        switch ending {
        case .save: open.model.saveCorrection()
        case .tab: open.model.selectInspectorTab(.clip)
        case .inspector: open.model.toggleInspector()
        case .quit: await open.model.settle()
        }
        #expect(open.texts == ["Cloud,", "one", "Claude", "two", "my", "cloud."])
        #expect(open.model.transcriptCorrection == nil)
        await until("the sheet goes") { open.window.attachedSheet == nil }
        await open.model.close()
    }

    @Test func aWindowCloseCorrectsOnePlace() async throws {
        let open = try await open()
        let url = open.studio.url
        await open.model.close()
        #expect(app.windows.isEmpty)
        #expect(
            try Session(contentsOf: url).words().map(\.text) == ["Cloud,", "one", "Claude", "two", "my", "cloud."])
    }

    var app: AppDelegate { base.app }

    @Test func aClickOutsideKeepsTheList() async throws {
        let open = try await open()
        base.clickOutside(open.window)
        #expect(open.model.transcriptCorrection?.list === open.list && !open.studio.canUndo)
        press("\u{1b}", 53, in: open.sheet)
        _ = try await button.waitForPopover(open.model, open.window)
        await open.model.close()
    }

    /// The words of `TranscriptFindTests` have "Word" and "word,".
    @Test func aTakeStartCorrectsOnePlace() async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await base.openForTake(hal)
        let editor = try base.start("word,", typing: "bird", model, window, pane)
        await button.counted(model)
        button.pressOptionReturn(editor)
        _ = try await button.waitForSheet(window)

        try await base.startTake(.record, model, studio)

        #expect(base.words(studio) == ["Word", "one", "bird,", "two", "keyword", "end"])
        #expect(model.transcriptCorrection == nil)
        await base.endTake(model, studio, hal)
        await model.close()
    }

    /// An agent job that ends changes the word of the popover, so its one correction is refused and holds the close.
    @Test func aRefusedTextHoldsTheCloseAndShowsThePopover() async throws {
        let open = try await open()
        try find.correct("cloud", to: "agent", open.studio)

        await open.model.close()

        try #require(!app.windows.isEmpty, "the close dropped the typed text")
        let editor = try await button.waitForPopover(open.model, open.window)
        #expect(open.model.transcriptCorrection?.note == L10n.errorCorrectChanged.text && editor.string == "Claude")
        base.press("\u{1b}", 53, editor)
        await open.model.close()
        #expect(app.windows.isEmpty)
    }

    @Test func anEditWhileTheSheetShowsMakesTheListAgain() async throws {
        let open = try await open()
        open.list.set(open.list.rows[0].id, on: false)

        try find.correct("one", to: "cloud", open.studio)

        await until("the list has the new place") { open.list.rows.count == 4 }
        #expect(open.list.rows.map { open.list.on.contains($0.id) } == [false, false, true, true])
        await find.settle(open.model)
        #expect(open.model.transcriptCorrection?.popover == nil, "the popover shows over the sheet")
        await open.model.close()
    }

    /// A sheet of 320 pt shows about 15 rows.
    @Test func theSheetBuildsTheRowsInView() async throws {
        let open = try await open((0..<600).map { (Double($0) * 0.03, Double($0) * 0.03 + 0.02, "cloud") })
        try #require(open.list.rows.count == 600)
        await until("the sheet draws rows") {
            open.sheet.contentView?.layoutSubtreeIfNeeded()
            return open.list.rowRuns > 0
        }
        await runLoopPass()
        open.sheet.contentView?.layoutSubtreeIfNeeded()
        #expect(open.list.rowRuns <= 100, "\(open.list.rowRuns) row bodies")
        await open.model.close()
    }

    /// The old and the new words are a sentence, and a place that stays has none.
    @Test func voiceOverReadsTheWholeRow() async throws {
        let (model, studio, _, _) = try await find.open([(1, 3, "A pod cast and a pod"), (3, 5, "cast, that is all")])
        let list = try CorrectAllList("pod cast", to: "podcast")
        await list.load(studio)
        #expect(
            list.rows.map { $0.label(englishText) } == [
                "A pod cast and a pod cast, that is all, \u{201C}pod cast\u{201D} becomes \u{201C}podcast\u{201D}, 0:01, Host",
                "A pod cast and a pod cast, that is all, 0:01, Host, \(L10n.errorCorrectBorder.text)",
            ])
        await model.close()
    }
}
