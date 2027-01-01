import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Correct All in the popover of a correction (decision 0023, Transcript pane: correct). Track t1 "Host" says "cloud"
/// in three paragraphs.
@Suite(.serialized) @MainActor struct CorrectAllButtonTests {
    let base: TranscriptCorrectionTests
    var find: TranscriptFindTests { base.find }

    init() throws { base = try TranscriptCorrectionTests() }

    static let words: [(Double, Double, String)] = [
        (1, 1.5, "Cloud,"), (1.5, 2, "one"), (6, 6.5, "cloud"), (6.5, 7, "two"), (11, 11.5, "my"), (11.5, 12, "cloud."),
    ]

    func button(_ model: SessionWindow) throws -> NSButton {
        try #require(model.transcriptCorrection?.popover?.allButton, "no popover shows")
    }

    /// Waits for the count of the newest text: each count starts the next one before the main actor is free.
    func counted(_ model: SessionWindow) async {
        await until("the count ends") { model.transcriptCorrection?.counting == nil }
    }

    func pressOptionReturn(_ editor: NSTextView) { find.press("\r", 36, .option, in: editor.window!) }

    func waitForSheet(_ window: NSWindow) async throws -> NSWindow {
        await until("the sheet shows") { window.attachedSheet != nil }
        return try #require(window.attachedSheet)
    }

    func waitForPopover(_ model: SessionWindow, _ window: NSWindow) async throws -> NSTextView {
        await until("the popover shows with the focus in its field") {
            guard let editor = model.transcriptCorrection?.popover?.editor else { return false }
            return window.attachedSheet == nil && editor.window?.isVisible == true
                && editor.window?.firstResponder === editor
        }
        return try base.editor(model)
    }

    /// Option-Return opens the list and changes nothing. Return in the same field corrects the one place.
    @Test func optionReturnOpensTheList() async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        var editor = try base.start("cloud", typing: "Claude", model, window, pane)
        await counted(model)

        pressOptionReturn(editor)

        _ = try await waitForSheet(window)
        #expect(model.transcriptCorrection?.list?.newText == "Claude" && model.transcriptCorrection?.popover == nil)
        #expect(base.words(studio) == Self.words.map(\.2) && !studio.canUndo)
        model.cancelCorrectAll()
        editor = try await waitForPopover(model, window)
        #expect(editor.string == "Claude")

        base.press("\r", 36, editor)

        #expect(base.words(studio) == ["Cloud,", "one", "Claude", "two", "my", "cloud."])
        #expect(model.transcriptCorrection == nil && window.attachedSheet == nil && studio.undoName == .correctWords)
        await model.close()
    }

    @Test func aClickOpensTheList() async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        _ = try base.start("cloud", typing: "Claude", model, window, pane)
        await counted(model)
        let button = try button(model)
        try #require(!button.isHidden && button.isEnabled)

        button.performClick(nil)

        _ = try await waitForSheet(window)
        #expect(model.transcriptCorrection?.list?.phrase == "cloud" && !studio.canUndo)
        await model.close()
    }

    /// The new text "cloud," changes only the place that has a capital, and "clouds," changes all three.
    @Test func eachLetterCountsAgain() async throws {
        let (model, _, window, pane) = try await find.open(Self.words)
        let editor = try base.start("Cloud,", typing: "cloud", model, window, pane)
        await counted(model)
        #expect(model.transcriptCorrection?.places == 1)
        #expect(try button(model).isHidden, "one place has the button")

        base.type("s", editor)
        await counted(model)

        #expect(model.transcriptCorrection?.places == 3)
        #expect(try !button(model).isHidden && button(model).isEnabled)
        await model.close()
    }

    @Test func anAgentEditCountsAgain() async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        _ = try base.start("cloud", typing: "Claude", model, window, pane)
        await counted(model)
        try #require(model.transcriptCorrection?.places == 3)

        try find.correct("one", to: "cloud", studio)
        await find.settle(model)
        await counted(model)

        #expect(model.transcriptCorrection?.places == 4)
        await model.close()
    }

    @Test func onePlaceHasNoButton() async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        var beeps = 0
        model.beep = { beeps += 1 }
        let editor = try base.start("one", typing: "won", model, window, pane)
        await counted(model)
        #expect(model.transcriptCorrection?.places == 1)
        #expect(try button(model).isHidden)

        pressOptionReturn(editor)

        #expect(beeps == 1 && model.transcriptCorrection?.list == nil && editor.string == "won" && !studio.canUndo)
        await model.close()
    }

    @Test func anUnchangedTextAndAnEmptyFieldTurnTheButtonOff() async throws {
        let (model, _, window, pane) = try await find.open(Self.words)
        var beeps = 0
        model.beep = { beeps += 1 }
        base.select("cloud", pane)
        base.pressReturn(in: window)
        let editor = try base.editor(model)
        let steps: [(String, UInt16, Bool)] = [("", 0, false), ("x", 7, true), ("\u{7f}", 51, false)]
        for (key, code, isOn) in steps {
            if !key.isEmpty { base.press(key, code, editor) }
            await counted(model)
            let button = try button(model)
            #expect(!button.isHidden && model.transcriptCorrection?.places == 3, "the text is \(editor.string)")
            #expect(button.isEnabled == isOn, "the text is \(editor.string)")
            if !isOn { pressOptionReturn(editor) }
        }
        #expect(editor.string.isEmpty && beeps == 2 && model.transcriptCorrection?.list == nil)
        await model.close()
    }

    @Test func aBusySessionTurnsTheButtonOff() async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        var beeps = 0
        model.beep = { beeps += 1 }
        let editor = try base.start("cloud", typing: "Claude", model, window, pane)
        await counted(model)
        let button = try button(model)
        try #require(button.isEnabled)

        studio.transport = .recording(take: 1)
        await until("the button goes off") { !button.isEnabled }
        pressOptionReturn(editor)
        #expect(beeps == 1 && model.transcriptCorrection?.list == nil && editor.string == "Claude")

        studio.transport = .idle
        await until("the button comes back") { button.isEnabled }
        await model.close()
    }

    /// No other task of the main actor runs between the last letter and the key, so the count cannot be ready.
    @Test(arguments: [false, true])
    func optionReturnWaitsForTheCount(aLetterComes: Bool) async throws {
        let (model, studio, window, pane) = try await find.open(Self.words)
        let editor = try base.start("cloud", typing: "Claude", model, window, pane)
        try #require(model.transcriptCorrection?.counting != nil, "the count is ready")

        pressOptionReturn(editor)
        #expect(model.transcriptCorrection?.list == nil, "the list opens before the count")
        if aLetterComes { base.type("s", editor) }
        await counted(model)

        #expect(model.transcriptCorrection?.list?.newText == (aLetterComes ? nil : "Claude"))
        #expect(!studio.canUndo)
        await model.close()
    }

    /// The popover holds the whole subtitle, and the wrong word is a part of it.
    @Test func aSubtitleCountsItsChangedPart() async throws {
        let cues: [(Double, Double, String)] = [
            (1, 2, "So cloud is here"), (3, 4, "and cloud there"), (5, 6, "or Cloud, too"),
        ]
        let (model, _, window, pane) = try await find.open(cues)
        base.select("So", to: "here", pane)
        base.pressReturn(in: window)
        let editor = try base.editor(model)
        try #require(editor.string == "So cloud is here")
        func typeAll(_ text: String) async {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            await counted(model)
        }
        await counted(model)
        #expect(try button(model).isHidden, "a subtitle with no change has the button")
        await typeAll("So cloud Code is here")
        #expect(try button(model).isHidden, "an added word alone has the button")

        await typeAll("So Claude is here")

        #expect(model.transcriptCorrection?.places == 3)
        pressOptionReturn(editor)
        let list = try #require(model.transcriptCorrection?.list)
        #expect(list.phrase == "cloud" && list.newText == "Claude")
        await model.close()
    }
}
