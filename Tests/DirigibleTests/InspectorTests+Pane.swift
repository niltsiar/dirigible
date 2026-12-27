import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The menu item, the width, the states, and the cost of the pane (criteria W1, W2, W3, W7).
extension InspectorTests {
    // MARK: W1

    /// W1: the item shows and hides the pane, keeps the preference, and keeps the focus outside
    /// the pane; a hide with the focus in the pane commits the typed text.
    @Test func theItemTogglesThePaneAndKeepsThePreference() async throws {
        #expect(app.inspectorItem(for: nil) == (title: .menuViewInspectorShow, enabled: false), "no window")
        let (model, studio, window, view) = try await open(try await package(), shown: false)
        #expect(!model.showsInspector)
        #expect(app.inspectorItem(for: model) == (title: .menuViewInspectorShow, enabled: true))

        model.toggleInspector()
        #expect(model.showsInspector && defaults.object(forKey: SessionWindow.inspectorKey) as? Bool == true)
        #expect(app.inspectorItem(for: model) == (title: .menuViewInspectorHide, enabled: true))
        #expect(window.firstResponder === view.lanes, "a show keeps the focus on the lanes")
        model.toggleInspector()
        #expect(!model.showsInspector && defaults.object(forKey: SessionWindow.inspectorKey) as? Bool == false)
        #expect(window.firstResponder === view.lanes, "a hide keeps the focus on the lanes")

        let editor = try await focusName(in: window)
        model.toggleInspector()
        try await Task.sleep(for: .milliseconds(100))
        // A field of a parallel suite can take the shared field editor; the window is then its own
        // first responder. The product never makes that state, and a
        // show that moves the focus gives it to the lanes or the pane.
        #expect(
            window.firstResponder === editor || window.firstResponder === window,
            "a show keeps the focus in the name field: \(String(describing: window.firstResponder))")

        model.timeline.marks = overA
        var fields = try await paneFields(window)
        try await type("-3", in: fields[0], window, model)
        model.toggleInspector()
        #expect(gain(studio, "A") == -3, "a hide commits the typed text")
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.inspectorDraft == nil, "a draft after the hide: \(String(describing: model.inspectorDraft))")
        #expect(window.firstResponder === view.lanes, "a hide gives the focus to the lanes")
        #expect(undoAll(model, studio) == 1, "a hide: one entry")

        model.toggleInspector()
        fields = try await paneFields(window)
        await focus(fields[0], window, model)
        model.toggleInspector()
        #expect(!studio.canUndo && window.firstResponder === view.lanes, "a hide with no typing: no edit")

        model.toggleInspector()
        let (second, _, _, _) = try await open(try await package("b"), shown: false)
        #expect(second.showsInspector, "a new window takes the preference")
        await second.close()
        await model.close()
    }

    // MARK: W2

    /// The width of the lanes scroll view after a layout.
    func layout(_ window: NSWindow) -> Double {
        window.contentView?.layoutSubtreeIfNeeded()
        return Double(window.contentView.flatMap(scrollView)?.frame.width ?? 0)
    }

    func scrollView(in view: NSView) -> TimelineScrollView? {
        view as? TimelineScrollView ?? view.subviews.lazy.compactMap(scrollView).first
    }
}
