import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// Find in the Transcript tab. Track t1 "Host" says "Word one" at 1 s, "word, two" at 6 s, and "keyword end" at
/// 11 s, so the query "word" has a match in each paragraph.
@Suite(.serialized) @MainActor struct TranscriptFindTests {
    let base: TranscriptPaneTests
    var app: AppDelegate { base.app }

    init() throws { base = try TranscriptPaneTests() }

    static let words: [(Double, Double, String)] = [
        (1, 1.5, "Word"), (1.5, 2, "one"), (6, 6.5, "word,"), (6.5, 7, "two"), (11, 11.5, "keyword"), (11.5, 12, "end"),
    ]
    /// The starts of the three matches of "word".
    static let starts: [Frames] = [48_000, 288_000, 528_000]

    func open(_ words: [(Double, Double, String)] = Self.words, name: String = "a") async throws
        -> (SessionWindow, Studio, NSWindow, TranscriptTextView)
    {
        let (model, studio, window, _) = try await base.open(try await base.package(name: name, words: words))
        model.transcriptFind.announce = { _ in }
        model.showTranscript()
        return (model, studio, window, try await base.waitForPane(window))
    }

    /// A key press as the app gives it to the key window: first the key equivalents, then the first responder.
    @discardableResult func press(
        _ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) -> Bool {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: code)!
        if window.performKeyEquivalent(with: event) { return true }
        if !flags.contains(.command) { window.sendEvent(event) }
        return false
    }

    func pressReturn(shift: Bool = false, in window: NSWindow) { press("\r", 36, shift ? .shift : [], in: window) }

    /// Gives the focus to the find field, types `query` over its text, and waits for the result.
    func find(_ query: String, _ model: SessionWindow, _ window: NSWindow) async {
        model.focusFind()
        for letter in query { press(String(letter), 0, in: window) }
        #expect(model.transcriptFind.query == query)
        await settle(model)
    }

    /// Waits until the pane shows the session and the search has its result.
    func settle(_ model: SessionWindow) async {
        await until("the search has its result") {
            model.window?.contentView?.layoutSubtreeIfNeeded()
            let find = model.transcriptFind
            return model.transcriptFollow.pane?.currentText != nil && find.build == nil && find.waiting == nil
        }
        await model.settleTransport()
    }

    func selected(_ pane: TranscriptTextView) -> String {
        (pane.string as NSString).substring(with: pane.selectedRange())
    }

    /// Corrects the word that shows `old` in an edit of an agent.
    func correct(_ old: String, to new: String, _ studio: Studio) throws {
        let word = try #require(studio.session.words().first { $0.text == old })
        let text = try CorrectedText(new)
        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords([word.occurrence], to: text)
        }
    }

    // MARK: Typing

    @Test func typingShowsTheFirstMatchAtThePlayheadAndDoesNotSeek() async throws {
        let (model, studio, window, pane) = try await open()
        await base.seek(studio, to: 100_000)

        await find("WÓRD", model, window)

        #expect(model.transcriptFind.matches == [0..<1, 2..<3, 4..<5] && model.transcriptFind.place == 1)
        #expect(selected(pane) == "word,", "a match selects whole words")
        #expect(model.timeline.selection.marks?.inPoint == Self.starts[1], "the lanes show the range of the match")
        #expect(studio.playhead == 100_000, "typing moved the playhead")
        #expect(model.transcriptFind.fieldHasFocus, "typing took the focus from the field")

        await base.seek(studio, to: 600_000)
        await find("word", model, window)
        #expect(selected(pane) == "Word", "with no match after the playhead, the first one shows")
        await model.close()
    }

    @Test func aQueryWithNoMatchKeepsTheSelection() async throws {
        let (model, studio, window, pane) = try await open()
        var beeps = 0
        model.beep = { beeps += 1 }
        await find("two", model, window)
        let (range, playhead) = (pane.selectedRange(), studio.playhead)

        await find("twox", model, window)

        #expect(model.transcriptFind.matches == [] && model.transcriptFind.placeText == L10n.transcriptFindNone.text)
        #expect(pane.selectedRange() == range && !model.canStepFind)
        pressReturn(in: window)
        await model.settleTransport()
        #expect(pane.selectedRange() == range && studio.playhead == playhead && beeps == 1)

        model.typeFind("")
        #expect(model.transcriptFind.placeText == nil && pane.selectedRange() == range, "an empty field has a count")
        await model.close()
    }

    /// The text changes while the search of the old text runs: the result is that of the new text.
    @Test func anEditDuringASearchGivesTheMatchesOfTheNewText() async throws {
        let (model, studio, window, pane) = try await open()
        model.focusFind()
        model.typeFind("word")
        try #require(model.transcriptFind.build != nil, "the search ended before the edit")
        try correct("Word", to: "Verb", studio)

        await settle(model)

        #expect(model.transcriptFind.matches == [2..<3, 4..<5])
        #expect(selected(pane) == "word,", "the first match of the new text shows")
        #expect(model.transcriptFind.fieldHasFocus)
        #expect(window.firstResponder !== pane)
        await model.close()
    }

    enum SecondEdit: CaseIterable { case beforeTheNewText, duringTheSearch }

    /// An edit changes the text, and a second one changes no word. The test gives the pane each text itself.
    @Test(arguments: SecondEdit.allCases)
    func anEditWithNoNewWordAfterATextEditKeepsNoOldMatch(_ second: SecondEdit) async throws {
        let (model, studio, window, pane) = try await open()
        await base.seek(studio, to: 0)
        await find("word", model, window)
        try #require(model.transcriptFind.place == 0)
        let revision = studio.sessionRevision
        var next = studio.session
        _ = try next.correctWords([next.words()[0].occurrence], to: CorrectedText("Verb"))
        let changed = await TranscriptTextView.build(next, notices: [], revision: revision + 1)
        let equal = await TranscriptTextView.build(next, notices: [], revision: revision + 2)
        func editTheGain() throws {
            try studio.edit(ripple: false) { s throws(SessionError) in try s.setGain(Gain(dB: -3)!, clip: "A") }
        }

        try correct("Word", to: "Verb", studio)
        try #require(pane.begin(revision: revision + 1))
        if second == .beforeTheNewText { try editTheGain() }
        pane.apply(changed)
        if second == .duringTheSearch { try editTheGain() }
        try #require(studio.sessionRevision == revision + 2 && pane.begin(revision: revision + 2))
        await model.transcriptFind.build?.value
        pane.apply(equal)
        await settle(model)

        try #require(model.transcriptFind.matches == [2..<3, 4..<5], "the matches are those of the old text")
        model.stepFind(.next)
        await model.settleTransport()
        #expect(selected(pane) == "word," && studio.playhead == Self.starts[1])
        await model.close()
    }

    // MARK: Steps

    @Test func theFirstStepGoesToTheMatchThatShows() async throws {
        let (model, studio, window, pane) = try await open()
        await base.seek(studio, to: 0)
        await find("word", model, window)
        try #require(selected(pane) == "Word" && studio.playhead == .zero)

        for (step, start) in (Self.starts + [Self.starts[0]]).enumerated() {
            pressReturn(in: window)
            await model.settleTransport()
            #expect(studio.playhead == start && model.transcriptFind.place == step % 3, "Return \(step + 1)")
        }
        pressReturn(shift: true, in: window)
        await model.settleTransport()
        #expect(studio.playhead == Self.starts[2] && selected(pane) == "keyword", "Shift-Return wraps to the last one")

        // Esc ends the typing, so the next step leaves the match that shows.
        await base.seek(studio, to: 0)
        model.typeFind("")
        await find("word", model, window)
        press("\u{1b}", 53, in: window)
        try #require(window.firstResponder === pane && selected(pane) == "Word", "Esc goes to the text and keeps it")
        model.stepFind(.next)
        await model.settleTransport()
        #expect(studio.playhead == Self.starts[1], "a step after Esc stayed on the match")
        await model.close()
    }

    /// A step starts from the selection: after the first match is no match any more, the next one is not skipped.
    @Test func aStepAfterAnEditOfTheMatchSkipsNone() async throws {
        let (model, studio, window, pane) = try await open()
        await find("word", model, window)
        pressReturn(in: window)
        await model.settleTransport()
        try #require(model.transcriptFind.place == 0)

        try correct("Word", to: "Verb", studio)
        // The step comes before the pane has the new text, so it waits for it.
        model.stepFind(.next)
        await settle(model)
        #expect(model.transcriptFind.matches == [2..<3, 4..<5])
        #expect(selected(pane) == "word," && model.transcriptFind.place == 0 && studio.playhead == Self.starts[1])

        // The cut takes the match away and moves the next one to its time.
        model.run(.deleteCloseGap)
        await settle(model)
        #expect(model.transcriptFind.place == nil, "no match is selected: \(selected(pane))")
        model.stepFind(.next)
        await settle(model)
        #expect(selected(pane) == "keyword" && model.transcriptFind.matches?.count == 1)
        await model.close()
    }

    // MARK: Follow

    @Test func thePlayDoesNotScrollFromAMatchWhileTheFieldHasTheFocus() async throws {
        let (model, _, window, pane) = try await base.scrolling("follow")
        model.transcriptFind.announce = { _ in }
        let far = try base.unit(500, in: pane)
        await find("w500", model, window)
        #expect(selected(pane) == "w500")
        let origin = pane.scrollOrigin
        let segment = try #require(try base.segments(of: far.text, in: pane).first)
        #expect(pane.visibleRect.contains(segment), "the match is not in view")
        try #require(model.transcriptFollow.isOn && origin > 0)

        model.transcriptTick(frame: try base.unit(10, in: pane).frames.lowerBound)
        #expect(pane.scrollOrigin == origin, "the follow scrolled away from the match")

        window.makeFirstResponder(pane)
        model.transcriptTick(frame: try base.unit(20, in: pane).frames.lowerBound)
        #expect(pane.scrollOrigin != origin, "with the focus in the text, the pane follows")
        await model.close()
    }
}
