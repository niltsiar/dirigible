import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// The correction of words in the Transcript tab. Track t1 "Host" says "Word one" at 1 s, "word, two" at 6 s, and
/// "keyword end" at 11 s.
@Suite(.serialized) @MainActor struct TranscriptCorrectionTests {
    let find: TranscriptFindTests
    var app: AppDelegate { find.app }

    init() throws { find = try TranscriptFindTests() }

    /// Selects the text from `first` to the end of `last` in the pane.
    func select(_ first: String, to last: String? = nil, _ pane: TranscriptTextView) {
        let text = pane.string as NSString
        let start = text.range(of: first).location
        let after = NSRange(location: start, length: text.length - start)
        pane.setSelectedRange(
            NSRange(location: start, length: NSMaxRange(text.range(of: last ?? first, range: after)) - start))
    }

    /// Return as the menu gives it to the app with the focus in `window`.
    func pressReturn(in window: NSWindow) {
        app.timeline(.renameTrack, event: key(.keyDown, "\r", code: 36, in: window), in: window)
    }

    /// The field of the open popover, with the focus.
    func editor(_ model: SessionWindow) throws -> NSTextView {
        let editor = try #require(model.transcriptCorrection?.popover?.editor, "no correction is open")
        let window = try #require(editor.window, "the popover does not show")
        #expect(window.firstResponder === editor, "the field has no focus")
        return editor
    }

    /// Selects a word, presses Return, and types `text` over it.
    func start(
        _ word: String, typing text: String, _ model: SessionWindow, _ window: NSWindow, _ pane: TranscriptTextView
    ) throws -> NSTextView {
        select(word, pane)
        pressReturn(in: window)
        let editor = try editor(model)
        type(text, editor)
        return editor
    }

    func type(_ text: String, _ editor: NSTextView) {
        for letter in text { find.press(String(letter), 0, in: editor.window!) }
    }

    func press(_ characters: String, _ code: UInt16, _ editor: NSTextView) {
        find.press(characters, code, in: editor.window!)
    }

    func words(_ studio: Studio) -> [String] { studio.session.words().map(\.text) }

    /// A mouse-down in the session window, on no control.
    func clickOutside(_ window: NSWindow) {
        window.sendEvent(try! click(.leftMouseDown, NSPoint(x: -50, y: -50), window))
    }

    // MARK: Return and Esc

    @Test func returnCorrectsTheSelectedWord() async throws {
        let (model, studio, window, pane) = try await find.open()
        await find.base.seek(studio, to: 100_000)

        let editor = try start("one", typing: "won", model, window, pane)
        #expect(model.renamingTrack == nil, "Return renames the track")
        press("\r", 36, editor)
        await find.settle(model)

        #expect(words(studio) == ["Word", "won", "word,", "two", "keyword", "end"])
        #expect(pane.string.contains("Word won") && find.selected(pane) == "won", "\(find.selected(pane)) is selected")
        #expect(model.transcriptCorrection == nil && window.firstResponder === pane && studio.playhead == 100_000)
        #expect(studio.undoName == .correctWords)
        model.undo()
        #expect(words(studio)[1] == "one" && !studio.canUndo, "the correction is not one undo entry")
        await model.close()
    }

    @Test func returnWithTheTextCursorInAWordCorrectsIt() async throws {
        let (model, _, window, pane) = try await find.open()
        let two = (pane.string as NSString).range(of: "two")
        for location in [two.location + 1, NSMaxRange(two)] {
            pane.setSelectedRange(NSRange(location: location, length: 0))
            pressReturn(in: window)
            let editor = try editor(model)
            #expect(editor.string == "two" && find.selected(pane) == "two")
            press("\u{1b}", 53, editor)
            #expect(model.transcriptCorrection == nil && window.firstResponder === pane)
        }
        await model.close()
    }

    @Test func aTypedWordKeepsTheMarkAfterIt() async throws {
        let (model, studio, window, pane) = try await find.open()
        let editor = try start("word,", typing: "bird", model, window, pane)
        #expect(editor.string == "bird,")
        press("\r", 36, editor)
        #expect(words(studio)[2] == "bird,")
        await model.close()
    }

    @Test func thePopoverFitsItsText() async throws {
        let words = (0..<60).map { n -> (Double, Double, String) in
            let start = 1 + Double(n) / 4
            return (start, start + 0.2, "word\(n)")
        }
        let (model, _, window, pane) = try await find.open(words)
        select("word0", to: "word59", pane)
        pressReturn(in: window)
        let editor = try editor(model)
        let scroll = try #require(editor.enclosingScrollView)
        let content = try #require(editor.window?.contentView)
        content.layoutSubtreeIfNeeded()

        #expect(editor.frame.width == scroll.contentSize.width, "the lines do not end at the edge of the field")
        #expect(editor.frame.height > scroll.contentSize.height, "the 60 words are on few lines")
        let frame = scroll.convert(scroll.bounds, to: content)
        #expect(frame.minX >= 10 && content.bounds.maxX - frame.maxX >= 10, "the field touches the edge")
        let height = content.bounds.height
        type("a", editor)
        content.layoutSubtreeIfNeeded()
        #expect(editor.string == "a" && content.bounds.height < height - 30, "the popover keeps its height")
        await model.close()
    }

    @Test func escMakesNoEdit() async throws {
        let (model, studio, window, pane) = try await find.open()
        let editor = try start("one", typing: "won", model, window, pane)
        press("\u{1b}", 53, editor)
        #expect(model.transcriptCorrection == nil && !studio.canUndo && words(studio)[1] == "one")
        #expect(window.firstResponder === pane && find.selected(pane) == "one")
        await model.close()
    }

    @Test func returnRemovesTheWordsOfAnEmptyField() async throws {
        let (model, studio, window, pane) = try await find.open()
        select("one", pane)
        pressReturn(in: window)
        let editor = try editor(model)
        #expect(model.transcriptCorrection?.note == L10n.transcriptCorrectHelp.text)
        press("\u{7f}", 51, editor)
        #expect(editor.string.isEmpty && model.transcriptCorrection?.note == L10n.transcriptCorrectRemoves.text)
        press("\r", 36, editor)
        #expect(words(studio) == ["Word", "word,", "two", "keyword", "end"])
        #expect(studio.session.clip("A")?.clip.length == 960_000, "the audio changed")
        await model.close()
    }

    @Test func returnWithWordsOfTwoTracksBeepsAndRenamesNoTrack() async throws {
        let (model, studio, window, pane) = try await find.open()
        try find.base.addBackchannel(studio)
        await until("the pane shows the words of the second track") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.string.contains("yeah") && pane.currentText != nil
        }
        var beeps = 0
        model.beep = { beeps += 1 }
        model.clickHeader("t1", flags: [])
        window.makeFirstResponder(pane)
        select("one", to: "yeah", pane)

        #expect(!model.canCorrectWords)
        pressReturn(in: window)

        #expect(beeps == 1 && model.renamingTrack == nil && model.transcriptCorrection == nil)
        await model.close()
    }

    // MARK: A click outside

    @Test func aClickOutsideAppliesAChangedTextOnly() async throws {
        let (model, studio, window, pane) = try await find.open()
        var editor = try start("one", typing: "won", model, window, pane)
        clickOutside(window)
        #expect(model.transcriptCorrection == nil && words(studio)[1] == "won")
        await find.settle(model)
        let revision = studio.sessionRevision

        editor = try start("two", typing: "", model, window, pane)
        press("\u{7f}", 51, editor)
        try #require(editor.string.isEmpty)
        clickOutside(window)
        #expect(model.transcriptCorrection == nil && studio.sessionRevision == revision, "the click removed the word")
        await model.close()
    }

    /// The save raises the revision, and until the next build no point of the pane has a word.
    @Test func aClickOnAnotherWordSavesAndSeeks() async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try start("one", typing: "won", model, window, pane)
        let two = try #require(pane.shown?.text.units[3])
        try #require(studio.playhead != two.frames.lowerBound)
        let point = pane.convert(try find.base.point(at: two.text, in: pane), to: nil)
        // The text view waits for the end of the gesture in `mouseDown`.
        let up = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                if let up = try? click(.leftMouseUp, point, window) { NSApp.postEvent(up, atStart: false) }
            }
        }
        RunLoop.main.add(up, forMode: .common)
        RunLoop.main.add(up, forMode: .eventTracking)

        window.sendEvent(try click(.leftMouseDown, point, window))
        up.invalidate()

        #expect(model.transcriptCorrection == nil && words(studio)[1] == "won")
        await model.settleTransport()
        #expect(studio.playhead == two.frames.lowerBound, "the click is lost")
        await model.close()
    }

    /// The menu is on while the popover has the focus.
    @Test func exportTranscriptSavesTheTypedTextFirst() async throws {
        let (model, studio, window, pane) = try await find.open()
        var panels: [String] = []
        app.chooseTranscriptExport = { _, _, _, _, done in
            panels.append(words(studio)[1])
            done(nil)
        }

        _ = try start("one", typing: "won", model, window, pane)
        model.run(.exportTranscript)
        #expect(panels == ["won"] && model.transcriptCorrection == nil)

        await find.settle(model)
        let editor = try refuse(model, window, pane)
        model.run(.exportTranscript)
        #expect(panels.count == 1, "a refused text does not stop the export")
        #expect(model.transcriptCorrection != nil && editor.string == "a\u{1}b")
        press("\u{1b}", 53, editor)
        await model.close()
    }

    @Test func theMenuOfAnotherWordSavesFirst() async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try start("one", typing: "won", model, window, pane)
        let two = try #require(pane.shown?.text.units[3])
        let point = pane.convert(try find.base.point(at: two.text, in: pane), to: nil)

        let item = try #require(pane.menu(for: try click(.rightMouseDown, point, window))?.items.first)

        #expect(model.transcriptCorrection == nil && words(studio)[1] == "won")
        pane.tryToPerform(try #require(item.action), with: nil)
        await until("the popover of the word under the click shows") {
            model.transcriptCorrection?.popover?.editor.string == "two"
        }
        await model.close()
    }

    func click(_ type: NSEvent.EventType, _ point: NSPoint, _ window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    enum Refusal: CaseIterable {
        case character, room, border

        var typed: String {
            switch self {
            case .character: "a\u{1}b"
            case .room: String(repeating: "a ", count: Session.correctionLimit + 1)
            case .border: "one x y z four"
            }
        }
        var note: String {
            switch self {
            case .character: L10n.errorCorrectText.text
            case .room: L10n.errorCorrectRoom.text
            case .border: L10n.errorCorrectBorder.text
            }
        }
    }

    /// The words of the suite, but `border` corrects two cues of a subtitle file.
    @Test(arguments: Refusal.allCases) func aRefusalKeepsTheTextAndSaysWhy(_ refusal: Refusal) async throws {
        let cues: [(Double, Double, String)] = [(1, 2, "one two"), (2, 3, "three four")]
        let (model, studio, window, pane) = try await find.open(
            refusal == .border ? cues : TranscriptFindTests.words)
        select("one", to: refusal == .border ? "four" : nil, pane)
        pressReturn(in: window)
        let editor = try editor(model)
        editor.insertText(refusal.typed, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))

        press("\r", 36, editor)
        clickOutside(window)

        let correction = try #require(model.transcriptCorrection, "the typed text is gone")
        #expect(correction.note == refusal.note && editor.string == refusal.typed && editor.window != nil)
        #expect(!studio.canUndo)
        type("x", editor)
        #expect(correction.note == L10n.transcriptCorrectHelp.text, "the line of the refusal stays after a letter")
        press("\u{1b}", 53, editor)
        await model.close()
    }

    // MARK: The other starts

    @Test func theMenuOfTheTextCorrectsTheWordUnderTheClick() async throws {
        let (model, _, window, pane) = try await find.open()
        select("one", pane)
        let two = try #require(pane.shown?.text.units[3])
        let point = pane.convert(try find.base.point(at: two.text, in: pane), to: nil)

        let item = try #require(pane.menu(for: try click(.rightMouseDown, point, window))?.items.first)

        #expect(item.title == L10n.menuEditCorrectWords.text && pane.validateMenuItem(item))
        pane.tryToPerform(try #require(item.action), with: nil)
        #expect(try editor(model).string == "two")
        await model.close()
    }

    @Test func voiceOverGetsTheFieldAndTheNewWords() async throws {
        let (model, _, window, pane) = try await find.open()
        var said: [String] = []
        model.transcriptFind.announce = { said.append($0) }
        select("one", pane)
        let action = try #require(
            pane.accessibilityCustomActions()?.first { $0.name == L10n.transcriptCorrectAction.text })
        #expect(action.handler?() == true)
        var editor = try editor(model)
        #expect(editor.accessibilityLabel() == L10n.transcriptCorrectLabel.text)
        #expect(editor.accessibilityHelp() == L10n.transcriptCorrectHelp.text)
        type("won", editor)
        press("\r", 36, editor)
        #expect(said == ["won"])
        await find.settle(model)

        pressReturn(in: window)
        editor = try self.editor(model)
        press("\u{7f}", 51, editor)
        press("\r", 36, editor)
        #expect(said == ["won", L10n.transcriptCorrectRemoved.text])
        await model.close()
    }
}
