import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The scroll of the transcript to the words of a take over a range (run record-selection, C10). The text of Host has
/// 600 words and is much taller than the pane.
@Suite(.serialized) @MainActor struct TranscriptTakeScrollTests {
    let base: TranscriptPaneTests
    let hal = CountingHAL()

    init() throws { base = try TranscriptPaneTests() }

    /// The window with an input for Host, and the pane at its top.
    private func open() async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let (model, studio, window, pane) = try await base.scrolling("take")
        studio.environment = hal.environment
        base.app.preRollSeconds = 5
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        }
        await until("the pane has the text of the new revision") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.currentText != nil
        }
        try #require(pane.scrollOrigin == 0)
        return (model, studio, window, pane)
    }

    private func select(_ range: Range<Frames>, _ model: SessionWindow) {
        model.timeline.selection = .range(
            Marks(inPoint: range.lowerBound, outPoint: range.upperBound, tracks: ["t1"]))
    }

    private func shows(_ unit: TranscriptText.Unit, in pane: TranscriptTextView) throws -> Bool {
        pane.visibleRect.contains(try #require(try base.segments(of: unit.text, in: pane).first))
    }

    private func cancel(_ model: SessionWindow, _ studio: Studio) async {
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
    }

    /// The pill makes its row higher, so the word is in view before and after the layout with the pill.
    @Test func aTakeScrollsToItsFirstWord() async throws {
        let (model, studio, window, pane) = try await open()
        let word = try base.unit(590, in: pane)
        select(word.frames.lowerBound..<(try base.unit(595, in: pane)).frames.upperBound, model)
        try #require(try !shows(word, in: pane))

        await model.recordSelection()

        #expect(try shows(word, in: pane), "at the start")
        await until("the pill shows") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.pillRuns[.transcript] != nil
        }
        #expect(try shows(word, in: pane), "with the pill")
        await cancel(model, studio)
        await model.close()
    }

    /// The word is in view one or more lines under the place that a scroll gives it.
    @Test func aWordInViewDoesNotMove() async throws {
        let (model, studio, _, pane) = try await open()
        pane.scrollToThird(try #require(pane.segmentFrames(of: try base.unit(300, in: pane).text).first))
        let (origin, word) = (pane.scrollOrigin, try base.unit(312, in: pane))
        let third = try #require(pane.enclosingScrollView).contentView.bounds.height / 3
        try #require(try shows(word, in: pane) && base.offset(of: word, in: pane) > third + 5)
        select(word.frames, model)

        await model.recordSelection()

        try #require(studio.session.recording != nil)
        #expect(pane.scrollOrigin == origin)
        await cancel(model, studio)
        await model.close()
    }

    /// The last word ends at 18.5 s. The second take starts with no pane on the screen.
    @Test func aTakeWithNoWordToShowStarts() async throws {
        let (model, studio, window, pane) = try await open()
        select(912_000..<940_000, model)
        await model.recordSelection()
        #expect(studio.session.recording != nil && pane.scrollOrigin == 0, "no word in the range")
        await cancel(model, studio)

        let word = try base.unit(590, in: pane)
        model.selectInspectorTab(.clip)
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }
        select(word.frames, model)
        await model.recordSelection()
        #expect(studio.session.recording != nil, "no pane")
        await cancel(model, studio)
        await model.close()
    }
}
