import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The selection paths of the pane, the tint, and the clears of the pane selection (criteria P7,
/// P9).
extension TranscriptSelectionTests {
    /// An arrow key with `flags`: 123 Left, 124 Right, 125 Down, 126 Up.
    func arrow(_ code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) -> NSEvent {
        let character = [123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey][
            Int(code), default: NSUpArrowFunctionKey]
        let text = String(Character(UnicodeScalar(UInt16(character))!))
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags.union([.numericPad, .function]), timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code)!
    }
    /// True for each paragraph of words that a redraw waits for. AppKit draws each paragraph in a view of its own.
    private func waiting(_ pane: TranscriptTextView) throws -> [Bool] {
        try ["Hello", "Second", "Third"].map { word in
            let text = try range(word, in: pane)
            let start = text.location - pane.noticeLength
            let frame = try #require(pane.segmentFrames(of: start..<start + text.length).first)
            let view = pane.subviews.flatMap(\.subviews).first {
                pane.convert($0.bounds, from: $0).contains(CGPoint(x: frame.midX, y: frame.midY))
            }
            return try #require(view, "no view draws \(word)").layer?.needsDisplay() == true
        }
    }

    /// Shows `selection`, after a display of what the pane shows now.
    private func show(_ selection: Selection, _ pane: TranscriptTextView) {
        drawn(pane)
        pane.show(selection)
    }

    private func drawn(_ pane: TranscriptTextView) {
        for view in pane.subviews.flatMap(\.subviews) { view.displayIfNeeded() }
    }

    @Test func aTintThatMovesRedrawsItsOldAndItsNewParagraph() async throws {
        let (model, _, window, _, pane) = try await shown()
        settle(window)
        show(Self.range(48_000, 72_000), pane)
        #expect(try waiting(pane) == [true, false, false])

        show(Self.range(528_000, 552_000), pane)

        #expect(try waiting(pane) == [true, false, true], "the tint of the old word stays on the screen")
        await model.close()
    }

    /// The ripple moves the words away from the range, and the text of the last paragraph does not change.
    @Test func aTintThatAnEditRemovesLeavesTheScreen() async throws {
        let (model, studio, window, _, pane) = try await shown()
        settle(window)
        let (old, revision) = (try #require(pane.shown), try #require(pane.shownRevision))
        var session = studio.session
        try session.rippleDelete(0..<24_000, on: session.tracks.map(\.id), naming: [])
        let built = await TranscriptTextView.build(session, notices: [], revision: revision + 1, over: (revision, old))
        show(Self.range(528_000, 552_000), pane)
        try #require(pane.tinted.count == 1 && pane.begin(revision: revision + 1))
        drawn(pane)

        pane.apply(built)

        #expect(pane.tinted.isEmpty)
        #expect(try waiting(pane)[2], "the tint of the word stays on the screen")
        await model.close()
    }
}
