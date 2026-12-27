import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The follow of the playhead in the pane (run transcript-1, landing 2, criteria P4, P18).
extension TranscriptPaneTests {
    /// A window with a short pane and 600 words in one paragraph, so the text is much taller than the pane.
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
}
