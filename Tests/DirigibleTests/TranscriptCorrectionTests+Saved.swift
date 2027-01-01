import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The selection and the row after a correction is saved.
extension TranscriptCorrectionTests {
    enum Save { case returnKey, clickOutside }

    /// The window of the suite. The guest says "yeah" on track t2 inside "Word one".
    func openWithReply() async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let (model, studio, window, pane) = try await find.open()
        try find.base.addBackchannel(studio)
        await until("the pane shows the reply") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.string.contains("Word one\nGuest · 0:00:01: yeah\n") && pane.currentText != nil
        }
        return (model, studio, window, pane)
    }

    /// Opens the correction of the selected words and replaces its whole text.
    func retype(_ text: String, _ model: SessionWindow, _ window: NSWindow) throws -> NSTextView {
        pressReturn(in: window)
        let editor = try editor(model)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        return editor
    }

    /// The new mark ends a sentence, so the reply stands between the two corrected words. Only the key can select a part
    /// of them: after the click the range stays, and it has the time of both words.
    @Test(arguments: [Save.returnKey, .clickOutside])
    func aNewSentenceMarkKeepsTheReplyOutOfTheSelection(_ save: Save) async throws {
        let (model, _, window, pane) = try await openWithReply()
        select("Word", to: "one", pane)
        let range = model.timeline.selection
        let editor = try retype("Word. one", model, window)

        switch save {
        case .returnKey: press("\r", 36, editor)
        case .clickOutside: clickOutside(window)
        }
        await until("the pane shows the correction") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.string.contains("Word.\nGuest · 0:00:01: yeah\none\n") && pane.currentText != nil
        }

        switch save {
        case .returnKey: #expect(find.selected(pane) == "Word.")
        case .clickOutside: #expect(pane.selectedRange().length == 0 && model.timeline.selection == range)
        }
        await model.close()
    }
}
