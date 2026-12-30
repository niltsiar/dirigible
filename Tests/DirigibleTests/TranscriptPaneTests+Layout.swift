import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp

/// The layout cost of an edit on the Transcript tab.
extension TranscriptPaneTests {
    @MainActor private final class Measures { var count = 0 }

    /// Counts how often SwiftUI measures its one subview.
    private struct Measured: Layout {
        let measures: Measures

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            MainActor.assumeIsolated { measures.count += 1 }
            return subviews[0].sizeThatFits(proposal)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    /// A new text has the room of the old one, so the tabs of the inspector and the window keep their sizes.
    @Test func aCorrectionDoesNotMeasureTheInspectorAgain() async throws {
        let (model, studio, _, _) = try await open(try await package())
        model.selectInspectorTab(.transcript)
        let measures = Measures()
        let size = NSSize(width: 320, height: 500)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: Measured(measures: measures) { InspectorView(model: model, studio: studio) })
        host.sizingOptions = []
        window.contentView = host
        let pane = try await waitForPane(window, focused: false)
        await runLoopPass()
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(pane.enclosingScrollView)
        let frame = scroll.convert(scroll.bounds, to: host)
        #expect(frame.width == size.width - 24, "the text has the width of the pane")
        #expect((host.isFlipped ? size.height - frame.maxY : frame.minY) == 12, "the text ends at the bottom margin")
        let before = measures.count
        #expect(before > 0)

        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords([s.words()[2].occurrence], to: CorrectedText("Another"))
        }
        await until("the pane shows the correction") {
            host.layoutSubtreeIfNeeded()
            return pane.currentText != nil && pane.string.contains("Another")
        }
        await runLoopPass()
        host.layoutSubtreeIfNeeded()

        #expect(measures.count == before, "the inspector was measured \(measures.count - before) times")
        #expect(scroll.convert(scroll.bounds, to: host) == frame)
        window.close()
        await model.close()
    }

    /// Only the lanes and the pane follow an edit. A run of the window body measures each view beside them.
    @Test func aCorrectionRunsNoBodyOfTheWindow() async throws {
        let (model, studio, window, _) = try await open(try await package())
        model.showTranscript()
        let pane = try await waitForPane(window)
        await runLoopPass()
        let before = model.bodyRuns.window
        #expect(before > 0)

        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords([s.words()[2].occurrence], to: CorrectedText("Another"))
        }
        await until("the pane shows the correction") { pane.string.contains("Another") }
        await runLoopPass()

        #expect(
            model.bodyRuns.window == before,
            "the correction ran \(model.bodyRuns.window - before) bodies of the window")
        await model.close()
    }
}
