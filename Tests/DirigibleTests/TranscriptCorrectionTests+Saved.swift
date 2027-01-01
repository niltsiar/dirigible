import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The selection and the row after a correction is saved.
extension TranscriptCorrectionTests {
    enum Save: CaseIterable { case returnKey, exportTranscript, clickOutside }

    /// The window of the suite, with a save panel of Export Transcript that is cancelled.
    func openWithExport() async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let opened = try await find.open()
        app.chooseTranscriptExport = { _, _, _, _, done in done(nil) }
        return opened
    }

    /// The window of the suite. The guest says "yeah" on track t2 inside "Word one".
    func openWithReply() async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let (model, studio, window, pane) = try await openWithExport()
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

    func save(_ save: Save, _ model: SessionWindow, _ window: NSWindow, _ editor: NSTextView) {
        switch save {
        case .returnKey: press("\r", 36, editor)
        case .exportTranscript: model.run(.exportTranscript)
        case .clickOutside: clickOutside(window)
        }
    }

    /// The new mark ends a sentence, so the reply stands between the two corrected words. A click outside selects no
    /// part of them: the range stays, and it has the time of both words.
    @Test(arguments: Save.allCases)
    func aNewSentenceMarkKeepsTheReplyOutOfTheSelection(_ save: Save) async throws {
        let (model, _, window, pane) = try await openWithReply()
        select("Word", to: "one", pane)
        let range = model.timeline.selection

        self.save(save, model, window, try retype("Word. one", model, window))
        await until("the pane shows the correction") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.string.contains("Word.\nGuest · 0:00:01: yeah\none\n") && pane.currentText != nil
        }

        switch save {
        case .returnKey, .exportTranscript: #expect(find.selected(pane) == "Word.")
        case .clickOutside: #expect(pane.selectedRange().length == 0 && model.timeline.selection == range)
        }
        await model.close()
    }

    @Test func exportTranscriptSelectsTheSavedWords() async throws {
        let (model, studio, window, pane) = try await openWithExport()
        select("one", pane)
        save(.exportTranscript, model, window, try retype("won it", model, window))
        #expect(model.transcriptCorrection == nil && words(studio).prefix(3) == ["Word", "won", "it"])
        await find.settle(model)
        #expect(find.selected(pane) == "won it")
        await model.close()
    }

    /// The edit of the agent gives the next text of the pane.
    @Test func aSaveWithNoChangeKeepsTheLaterSelection() async throws {
        let (model, studio, window, pane) = try await openWithExport()
        select("one", pane)
        let revision = studio.sessionRevision
        save(.exportTranscript, model, window, try retype("one ", model, window))
        try #require(model.transcriptCorrection == nil && studio.sessionRevision == revision)

        select("two", pane)
        try find.correct("end", to: "stop", studio)
        await find.settle(model)

        #expect(find.selected(pane) == "two")
        await model.close()
    }

    /// The row under the text, after the build and the count.
    func row(_ model: SessionWindow) async -> String {
        await find.settle(model)
        await model.transcriptLost.count?.value
        return model.transcriptLost.words
    }

    /// Another count of words gives each word a new ID, and an Undo gives the old ones back.
    @Test(arguments: Save.allCases) func theRowNamesNoCorrectedWord(_ save: Save) async throws {
        let (model, studio, window, pane) = try await openWithReply()
        select("Word", to: "one", pane)
        #expect(await row(model) == "Guest (1): yeah")

        self.save(save, model, window, try retype("Word won it", model, window))
        #expect(words(studio).contains("won"))
        #expect(await row(model) == "Guest (1): yeah", "after the correction")

        model.undo()
        #expect(words(studio).contains("one"))
        #expect(await row(model) == "Guest (1): yeah", "after Undo")

        model.redo()
        #expect(words(studio).contains("won"))
        #expect(await row(model) == "Guest (1): yeah", "after Redo")
        await model.close()
    }

    enum NewSelection: CaseIterable {
        case drag, menu, returnKey

        var row: String { self == .returnKey ? "Host (1): Word" : "Guest (2): yes yes" }
    }

    /// The user selects words of the host while the correction of the reply is open. The row names each word that Cut
    /// removes with the last selection.
    @Test(arguments: NewSelection.allCases)
    func theRowNamesTheCorrectedWordsOutsideTheSelection(_ selection: NewSelection) async throws {
        let (model, studio, window, pane) = try await openWithReply()
        select("yeah", pane)
        let editor = try retype("yes yes", model, window)

        switch selection {
        case .drag:
            // The end of `mouseDown`: the text has the new selection, and then the click saves.
            select("Word", to: "one", pane)
            model.clickOutsideCorrection()
        case .menu:
            let word = try #require(pane.shown?.text.units[0])
            let point = pane.convert(try find.base.point(at: word.text, in: pane), to: nil)
            _ = pane.menu(for: try click(.rightMouseDown, point, window))
        case .returnKey:
            select("Word", to: "one", pane)
            press("\r", 36, editor)
        }

        #expect(model.transcriptCorrection == nil && words(studio).filter { $0 == "yes" }.count == 2)
        #expect(await row(model) == selection.row)
        await model.close()
    }
}
