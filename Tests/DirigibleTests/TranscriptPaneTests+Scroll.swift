import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The follow of the playhead in the pane (run transcript-1, landing 2, criteria P4, P18).
extension TranscriptPaneTests {
    /// A window with a short pane and 600 words with no pause, so the text is much taller than the pane.
    func scrolling(_ name: String) async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        var words: [(Double, Double, String)] = []
        for index in 0..<600 {
            let start: Double = 0.5 + Double(index) * 0.03
            words.append((start, start + 0.03, "w\(index)"))
        }
        let (model, studio, window, _) = try await open(try await package(name: name, words: words))
        window.setFrame(NSRect(x: 100, y: 100, width: 1000, height: 500), display: true)
        model.showTranscript()
        let pane = try await waitForPane(window)
        window.contentView?.layoutSubtreeIfNeeded()
        return (model, studio, window, pane)
    }

    func unit(_ index: Int, in pane: TranscriptTextView) throws -> TranscriptText.Unit {
        try #require(pane.shown).text.units[index]
    }

    /// A scroll-wheel event, as the mouse makes it: `lines` is the vertical distance in lines.
    func scrollWheel(_ lines: Int32) throws -> NSEvent {
        let cg = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
        return try #require(NSEvent(cgEvent: cg))
    }

    /// How far the top of `unit` is from the top of the visible text.
    func offset(of unit: TranscriptText.Unit, in pane: TranscriptTextView) throws -> Double {
        let segment = try #require(try segments(of: unit.text, in: pane).first)
        return segment.minY - pane.scrollOrigin
    }

    /// The second click of a double-click lands on the word of the first one, also with the follow off.
    @Test(arguments: [true, false]) func aClickDoesNotScrollTheTextUnderTheMouse(follows: Bool) async throws {
        let (model, studio, _, pane) = try await scrolling("click")
        model.transcriptTick(frame: try unit(300, in: pane).frames.lowerBound)
        if !follows { pane.scrollWheel(with: try scrollWheel(-2)) }
        try #require(model.transcriptFollow.isOn == follows)
        let word = try unit(310, in: pane)
        let origin = pane.scrollOrigin
        let point = try point(at: word.text, in: pane)
        try #require(pane.visibleRect.contains(point))

        pane.click(at: point)
        await model.settleTransport()
        model.transcriptTick(frame: studio.playhead)

        #expect(pane.marked == [word.text] && pane.scrollOrigin == origin, "the click moved the text")
        #expect(model.transcriptFollow.isOn)
        let height = try #require(pane.enclosingScrollView).contentView.bounds.height
        let later = try unit(400, in: pane)
        model.transcriptTick(frame: later.frames.lowerBound)
        #expect(abs(try offset(of: later, in: pane) - height / 3) < 1, "the follow goes on at the next word")
        await model.close()
    }

    /// P4, P18: the toggle, a play start, and a seek turn the follow on from the off state. The
    /// toggle also scrolls to the current unit.
    @Test func followTurnsOnFromEachState() async throws {
        let (model, studio, _, pane) = try await scrolling("on")
        let follow = model.transcriptFollow
        let height = try #require(pane.enclosingScrollView).contentView.bounds.height
        let frame = try unit(300, in: pane).frames.lowerBound
        await seek(studio, to: frame)
        model.transcriptTick(frame: frame)

        let wheel = try scrollWheel(-5)
        func off() {
            pane.scrollWheel(with: wheel)
            #expect(!follow.isOn)
        }
        off()
        model.toggleTranscriptFollow()
        #expect(follow.isOn, "the toggle")
        let third = try offset(of: try unit(300, in: pane), in: pane)
        #expect(abs(third - height / 3) < 1, "the toggle scrolls to the current unit: \(third)")

        off()
        model.transport(.playStop)
        await model.settleTransport()
        #expect(follow.isOn, "a play start")
        model.transport(.playStop)
        await model.settleTransport()

        off()
        model.transport(.seek(.frame(frame)))
        await model.settleTransport()
        #expect(follow.isOn, "a seek")

        model.toggleTranscriptFollow()
        #expect(!follow.isOn, "the toggle turns the follow off")
        await model.close()
    }

    /// The edit gives the pane a new text, so the height of the text out of view is an estimate until its layout.
    @Test(arguments: ["search", "follow"]) func aFarWordStaysAtItsPlace(step: String) async throws {
        let (model, studio, window, pane) = try await scrolling(step)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t1", to: "Anna") }
        await until("the pane has the new text") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.currentText != nil && pane.string.contains("Anna")
        }
        let word = try unit(450, in: pane)
        let third = try #require(pane.enclosingScrollView).contentView.bounds.height / 3

        if step == "search" { pane.pick(450..<451) } else { model.transcriptTick(frame: word.frames.lowerBound) }

        for moment in ["at once", "after the layout"] {
            let offset = try offset(of: word, in: pane)
            #expect(abs(offset - third) < 1, "\(moment): \(offset), not \(third)")
            pane.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        await model.close()
    }

    /// Between two words, and after the last one, no word is current.
    @Test func aNewPaneWithNoCurrentWordKeepsTheScroll() async throws {
        let (model, studio, window, pane) = try await scrolling("gap")
        for frame in [try unit(590, in: pane).frames.lowerBound, 900_000] {
            await seek(studio, to: frame)
            model.transcriptTick(frame: frame)
        }
        let origin = pane.scrollOrigin
        try #require(model.transcriptFollow.isOn && pane.marked.isEmpty && origin > 0)

        model.selectInspectorTab(.clip)
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }
        model.showTranscript()
        let new = try await waitForPane(window)

        #expect(new !== pane && abs(new.scrollOrigin - origin) < 1, "\(new.scrollOrigin), not \(origin)")
        await model.close()
    }
}
