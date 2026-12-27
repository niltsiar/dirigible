import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Copy, Cut, and Delete from each start state (criteria P10, P16).
extension TranscriptSelectionTests {
    /// A pasteboard of the test for the text of the pane (P16).
    func ownBoard(for pane: TranscriptTextView) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        pane.pasteboard = board
        return board
    }

    func copyKey(_ window: NSWindow) { app.timeline(.copy, event: key(.keyDown, "c", code: 8, in: window), in: window) }
    func cutKey(_ window: NSWindow) { app.timeline(.cut, event: key(.keyDown, "x", code: 7, in: window), in: window) }

    /// P16 (a) to (d): the text of the tinted units goes to the pasteboard for a pane selection and
    /// for a lanes range; with no range nothing changes; a range with no unit copies the range and
    /// keeps the pasteboard.
    @Test func copyWritesTheText() async throws {
        let (model, studio, window, _, pane) = try await shown()
        let board = ownBoard(for: pane)
        defer { board.releaseGlobally() }

        // (a) A pane selection over a header: a line break, no header.
        pane.setSelectedRange(try range("there", "Second", in: pane))
        copyKey(window)
        #expect(board.string(forType: .string) == "there\nSecond")
        #expect(app.clipboard?.excerpt == (try model.timeline.selection.excerpt(in: studio.session)))

        // (b) A lanes range on t1 with no pane selection: the tinted units.
        let lanes = Selection.range(Marks(inPoint: 280_000, outPoint: 324_001, tracks: ["t1"]))
        model.timeline.selection = lanes
        await until("the lanes range clears the pane selection") {
            settle(window)
            return pane.selectedRange().length == 0
        }
        copyKey(window)
        #expect(board.string(forType: .string) == "Second part")
        #expect(app.clipboard?.excerpt == (try lanes.excerpt(in: studio.session)))

        // (c) No range.
        model.timeline.selection = .none
        var (count, clipboard) = (board.changeCount, app.clipboard)
        copyKey(window)
        #expect(board.changeCount == count, "no range: no text")
        #expect(app.clipboard == clipboard, "and no copy")

        // (d) A range in the gap after "part": the range copies, the text stays.
        let gap = Self.range(400_000, 500_000)
        model.timeline.selection = gap
        (count, clipboard) = (board.changeCount, app.clipboard)
        copyKey(window)
        #expect(app.clipboard?.excerpt == (try gap.excerpt(in: studio.session)))
        #expect(app.clipboard != clipboard)
        #expect(board.changeCount == count, "no unit: no text")

        pane.setSelectedRange(try range("there", "Second", in: pane))
        cutKey(window)
        #expect(board.string(forType: .string) == "there\nSecond", "Cut writes the words before the ripple")
        await model.close()
    }
}
