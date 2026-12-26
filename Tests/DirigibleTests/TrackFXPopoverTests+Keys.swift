import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp

/// The keys that a focused slider of the popover takes, and the windows whose keys count (criterion
/// C3 of run ui-polish-release-9). The key monitor sees each key-down of the app, and a window keeps
/// its first responder when it is not key.
extension TrackFXPopoverTests {
    private func makePanel(with view: NSView) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        panel.contentView?.addSubview(view)
        return panel
    }

    /// True when the popover in `panel` takes `event`: the menu and the session window do not get it.
    private func takes(
        _ event: NSEvent, in panel: NSWindow, attachedTo parent: NSWindow?, dropDraft: () -> Void = {}
    ) -> Bool {
        FXPopoverAnchorView.panelKey(
            event, in: panel, attachedTo: parent, play: { Issue.record("the key plays") },
            close: { Issue.record("the key closes the popover") }, dropDraft: dropDraft) == nil
    }

    /// Shift-Right is the key of Transport > Next Clip, and a menu key acts before a control gets it.
    /// So the popover takes an arrow and a Shift-arrow for a focused slider. The keys of an attached
    /// popover come with its own window or with the window of the `FX` button.
    @Test func aShiftArrowOnASliderDoesNotReachTheMenu() throws {
        for attached in [true, false] {
            let (slider, calls) = EffectSliderTests.slider(.eqGain, value: 0)
            let (panel, session) = (makePanel(with: slider), makePanel(with: NSView()))
            let button = NSButton(title: "Low cut", target: nil, action: nil)
            panel.contentView?.addSubview(button)
            let parent: NSWindow? = attached ? session : nil
            for source in attached ? [panel, session] : [panel] {
                try #require(panel.makeFirstResponder(slider))
                let edits = calls.commits.count
                #expect(takes(arrowKey(.right, shift: true, in: source), in: panel, attachedTo: parent))
                #expect(takes(arrowKey(.left, in: source), in: panel, attachedTo: parent))
                #expect(calls.commits.count == edits + 2, "attached \(attached): one edit for each key")

                panel.makeFirstResponder(button)
                #expect(!takes(arrowKey(.right, shift: true, in: source), in: panel, attachedTo: parent), "a button")
                panel.makeFirstResponder(nil)
                #expect(!takes(arrowKey(.right, shift: true, in: source), in: panel, attachedTo: parent), "no focus")
                panel.makeFirstResponder(slider)
                slider.isEnabled = false
                #expect(!takes(arrowKey(.right, in: source), in: panel, attachedTo: parent), "a slider that is off")
                slider.isEnabled = true
                #expect(calls.commits.count == edits + 2, "attached \(attached): no other edit")
            }
        }
    }

    /// A key of a window that does not show the popover comes back and changes nothing: the session
    /// window beside a detached panel, a second detached panel, and a sheet beside an attached popover.
    @Test func aKeyOfAnotherWindowComesBack() throws {
        let (first, firstCalls) = EffectSliderTests.slider(.eqGain, value: 0)
        let (second, secondCalls) = EffectSliderTests.slider(.eqGain, value: 0)
        let (panel, other, session) = (makePanel(with: first), makePanel(with: second), makePanel(with: NSView()))
        try #require(panel.makeFirstResponder(first) && other.makeFirstResponder(second))
        #expect(!takes(arrowKey(.right, in: session), in: panel, attachedTo: nil), "the session window")
        #expect(!takes(arrowKey(.right, in: other), in: panel, attachedTo: nil), "a second panel")
        #expect(!takes(arrowKey(.right, in: other), in: panel, attachedTo: session), "a sheet")
        #expect(firstCalls.commits == [], "no edit of the track of the first panel")
        #expect(takes(arrowKey(.right, in: other), in: other, attachedTo: nil) && secondCalls.commits == [5])

        let field = NSTextField(frame: NSRect(x: 10, y: 40, width: 200, height: 24))
        field.stringValue = "120"
        panel.contentView?.addSubview(field)
        try #require(panel.makeFirstResponder(field))
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.insertText("5000", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        var drops = 0
        for (source, parent) in [(session, nil), (other, nil), (other, session)] as [(NSWindow, NSWindow?)] {
            let escape = key(.keyDown, "\u{1b}", code: 53, in: source)
            let taken = takes(escape, in: panel, attachedTo: parent, dropDraft: { drops += 1 })
            #expect(!taken, "Esc comes back")
            #expect(panel.firstResponder === editor && editor.string == "5000" && drops == 0, "the typed value stays")
        }
        let escape = key(.keyDown, "\u{1b}", code: 53, in: panel)
        let taken = takes(escape, in: panel, attachedTo: nil, dropDraft: { drops += 1 })
        #expect(taken && drops == 1 && field.stringValue == "120", "Esc of the panel ends the edit")
    }

    /// The keys of a detached panel come with the window of the `FX` button. While a control of the panel
    /// has the focus, the popover takes a Shift-arrow, and Esc in a field ends only the edit. After a
    /// click in the lanes, each key is for the session.
    @Test func aDetachedPanelTakesItsKeysFromTheWindowOfTheButton() throws {
        let (slider, calls) = EffectSliderTests.slider(.eqGain, value: 0)
        let field = NSTextField(frame: NSRect(x: 10, y: 40, width: 200, height: 24))
        field.stringValue = "120"
        let (panel, lanes) = (makePanel(with: slider), NSView())
        panel.contentView?.addSubview(field)
        let session = ParentWindow(
            contentRect: panel.frame, styleMask: [.titled], backing: .buffered, defer: false)
        session.contentView?.addSubview(lanes)
        func takesNow(_ event: NSEvent, dropDraft: () -> Void = {}) -> Bool {
            let parent = FXPopoverAnchorView.keyParent(session, of: panel, detached: true)
            return takes(event, in: panel, attachedTo: parent, dropDraft: dropDraft)
        }

        try #require(panel.makeFirstResponder(slider))
        session.focus = slider
        #expect(takesNow(arrowKey(.right, shift: true, in: session)) && calls.commits == [30], "a slider")
        session.focus = lanes
        #expect(!takesNow(arrowKey(.right, shift: true, in: session)) && calls.commits == [30], "the lanes")

        try #require(panel.makeFirstResponder(field))
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.insertText("5000", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let escape = key(.keyDown, "\u{1b}", code: 53, in: session)
        var drops = 0
        let inLanes = takesNow(escape, dropDraft: { drops += 1 })
        #expect(!inLanes && drops == 0 && editor.string == "5000", "Esc in the lanes keeps the typed value")
        session.focus = editor
        let inField = takesNow(escape, dropDraft: { drops += 1 })
        #expect(inField && drops == 1 && field.stringValue == "120", "Esc in the field ends the edit")
    }

    /// While a control of a detached panel has the focus, an attached popover of another track takes no key
    /// of the session window: Esc ends the edit in the panel and does not close the popover.
    @Test func anAttachedPopoverLeavesTheKeysOfADetachedPanel() {
        let (panel, attached, lanes) = (makePanel(with: NSView()), makePanel(with: NSView()), NSView())
        let session = ParentWindow(
            contentRect: panel.frame, styleMask: [.titled], backing: .buffered, defer: false)
        session.contentView?.addSubview(lanes)
        func takesKeys() -> Bool {
            FXPopoverAnchorView.keyParent(session, of: attached, detached: false) === session
        }
        session.focus = panel.contentView
        #expect(!takesKeys(), "the focus is in the detached panel")
        session.focus = attached.contentView
        #expect(takesKeys(), "the focus is in the popover")
        session.focus = lanes
        #expect(takesKeys(), "the focus is in the lanes")
        session.focus = session
        #expect(takesKeys(), "no control has the focus")
    }
}

/// The window of the `FX` button, which has the focused control of its popover as its first responder.
private final class ParentWindow: NSWindow {
    var focus: NSResponder?
    override var firstResponder: NSResponder? { focus }
}
