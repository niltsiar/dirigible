import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp

/// The end of an edit in a Details field (record 0083 D7, criterion C14): Esc is the only end that
/// drops the typed value.
extension TrackFXPopoverTests {
    /// The Details of track `t1` in the Voice preset, in a window, and the field that shows `digits`
    /// with no group separator of the locale: 80 is the low cut, and 3000 is the Mid frequency.
    func details(_ model: SessionWindow, field digits: String) async throws -> (NSWindow, NSTextField) {
        model.applyEQPreset(.voice, track: "t1")
        let host = NSHostingView(rootView: LiveEQDetails(model: model, track: "t1"))
        let rect = NSRect(x: 0, y: 0, width: 320, height: 200)
        let panel = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        panel.contentView = host
        await until("the field of \(digits) shows") { Self.field(digits, in: panel) != nil }
        return (panel, try #require(Self.field(digits, in: panel)))
    }

    /// Runs 20 layout passes of the window, each followed by a main-actor turn, so SwiftUI ends a
    /// focus move. A pass is no wall-clock wait.
    func settle(_ window: NSWindow) async {
        for _ in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
    }

    /// Gives `field` the focus as a click does, so SwiftUI sets the focus state before the first key.
    /// All windows of the test process share one SwiftUI field editor, and a field of a parallel
    /// suite can take it at any main-actor turn. So the wait takes the focus again at each poll, and
    /// ends when the panel has the editor and SwiftUI has the focus state (the draft exists). No
    /// await comes between the return and the keys of the caller.
    func focus(_ field: NSTextField, in panel: NSWindow, _ model: SessionWindow) async throws -> NSTextView {
        try #require(panel.makeFirstResponder(field))
        await settle(panel)
        await until("the panel keeps the focus") {
            panel.contentView?.layoutSubtreeIfNeeded()
            guard let editor = field.currentEditor(), panel.firstResponder === editor else {
                panel.makeFirstResponder(field)
                return false
            }
            return model.detailsDrafts["t1"] != nil
        }
        let editor = try #require(field.currentEditor() as? NSTextView, "the field has the focus")
        try #require(panel.firstResponder === editor, "the field has the focus")
        return editor
    }

    /// The opacity of `view` on the screen: SwiftUI can set it on a view or on a layer around the control.
    static func opacity(of view: NSView) -> Double {
        sequence(first: view, next: \.superview).reduce(1) { opacity, view in
            opacity * min(Double(view.alphaValue), Double(view.layer?.opacity ?? 1))
        }
    }

    static func field(_ digits: String, in panel: NSWindow) -> NSTextField? {
        views(panel.contentView ?? NSView()).compactMap { $0 as? NSTextField }
            .first { $0.isEditable && $0.stringValue.filter(\.isNumber) == digits }
    }

    /// A focus move to no field with no Esc (a click on a slider, Tab onto a pop-up with Full Keyboard
    /// Access) keeps the typed value as one edit. A refused value beeps once, and the field shows the
    /// old value.
    @Test func aFocusLossWithNoEscKeepsTheTypedValue() async throws {
        let (model, studio) = try await model()
        var beeps = 0
        model.beep = { beeps += 1 }
        let (panel, lowCut) = try await details(model, field: "80")
        let revision = studio.sessionRevision
        func typeAndLeave(_ text: String) async throws {
            let editor = try await focus(lowCut, in: panel, model)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            panel.makeFirstResponder(nil)
            await settle(panel)
        }

        try await typeAndLeave("120")
        let kept = try eq(studio).highPass?.hertz
        #expect(kept == 120 && studio.sessionRevision == revision + 1 && beeps == 0, "the focus loss keeps 120 Hz")
        #expect(lowCut.stringValue.filter(\.isNumber) == "120", "the field shows 120 Hz")

        try await typeAndLeave("10")
        let afterRefusal = try eq(studio).highPass?.hertz
        let edits = studio.sessionRevision - revision
        #expect(afterRefusal == 120 && edits == 1 && beeps == 1, "a refused value beeps once and changes nothing")
        #expect(lowCut.stringValue.filter(\.isNumber) == "120", "the field shows 120 Hz again")
        await model.close()
    }

    /// Esc drops the typed value: the field shows the old value, and the focus changes after Esc make
    /// no edit.
    @Test func escDropsTheTypedValueAtEachLaterFocusChange() async throws {
        let (model, studio) = try await model()
        let (panel, lowCut) = try await details(model, field: "80")
        let midHertz = try #require(Self.field("3000", in: panel))
        let revision = studio.sessionRevision
        let editor = try await focus(lowCut, in: panel, model)
        editor.insertText("150", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let escape = key(.keyDown, "\u{1b}", code: 53, in: panel)
        let left = FXPopoverAnchorView.panelKey(
            escape, in: panel, attachedTo: nil, play: {}, close: {}, dropDraft: { model.dropDetailsEdit("t1") })
        await settle(panel)
        #expect(left == nil && lowCut.stringValue.filter(\.isNumber) == "80", "Esc shows the old value")

        _ = try await focus(midHertz, in: panel, model)
        panel.makeFirstResponder(nil)
        await settle(panel)
        let kept = try eq(studio).highPass?.hertz
        #expect(kept == 80 && studio.sessionRevision == revision, "no edit after Esc")
        #expect(lowCut.stringValue.filter(\.isNumber) == "80", "the field shows 80 Hz")
        await model.close()
    }

    /// A click on the word Details opens the group, as its arrow does, and a second click closes it.
    @Test func aClickOnTheWordDetailsOpensAndClosesTheGroup() async throws {
        let (model, _) = try await model()
        model.applyEQPreset(.voice, track: "t1")
        let section = LiveSection(model: model, value: .eqGain).frame(width: 600)
        // The word is in the last line of the closed section, after the arrow. The section stays at the top of
        // its room, so the word does not move when the group opens.
        let top = NSHostingView(rootView: section).fittingSize.height - 8
        let host = NSHostingView(rootView: section.frame(height: 600, alignment: .top))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        await settle(window)
        func shows() -> Bool { Self.field("80", in: window) != nil }
        try #require(!shows(), "the group is closed at the start")
        for open in [true, false] {
            let point = host.convert(NSPoint(x: 40, y: top), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
                await runLoopPass()
            }
            await until("the click \(open ? "opens" : "closes") the group") {
                window.contentView?.layoutSubtreeIfNeeded()
                return shows() == open
            }
        }
        window.close()
        await model.close()
    }

    /// With the EQ off, the two shape menus are dim, as the text beside them is (0083 D7). In Dark Mode
    /// the quiet text has the color of the label, so nothing is dim.
    @Test func theShapeMenusAreDimWhileTheEQIsOff() async throws {
        let (model, _) = try await model()
        let (panel, _) = try await details(model, field: "80")
        func untilOpacity(_ opacity: Double, _ message: String) async {
            await until("the opacity is \(opacity): \(message)") {
                panel.contentView?.layoutSubtreeIfNeeded()
                let menus = Self.views(panel.contentView ?? NSView()).filter { $0 is NSPopUpButton }
                return menus.map(Self.opacity) == [opacity, opacity]
            }
        }
        panel.appearance = NSAppearance(named: .aqua)
        await untilOpacity(1, "the EQ is on")
        model.setEQPower(false, track: "t1")
        await untilOpacity(0.75, "the EQ is off")
        panel.appearance = NSAppearance(named: .darkAqua)
        await untilOpacity(1, "the EQ is off in Dark Mode")
        await model.close()
    }

    /// A field of a parallel suite takes the one field editor of the test process each time the panel
    /// gets it. The typed value and the preset after it still make two edits: the focus helper takes
    /// the focus again, as long as it needs.
    @Test func aTypedValueStaysWhenAnotherWindowTakesTheFieldEditor() async throws {
        let (model, studio) = try await model()
        let (panel, midHertz) = try await details(model, field: "3000")
        let other = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered,
            defer: false)
        other.contentView = NSHostingView(rootView: OtherWindowField())
        var found: NSTextField?
        await until("the field of the other window shows") {
            other.contentView?.layoutSubtreeIfNeeded()
            found = other.contentView.flatMap(firstEditableField)
            return found != nil
        }
        let thiefField = try #require(found)
        let thefts = Thefts()
        let observation = panel.observe(\.firstResponder, options: [.new]) { panel, _ in
            MainActor.assumeIsolated {
                guard (panel.firstResponder as? NSTextView)?.isFieldEditor == true, thefts.started < 10 else { return }
                thefts.started += 1
                Task { @MainActor in
                    if other.makeFirstResponder(thiefField) { thefts.taken += 1 }
                }
            }
        }
        defer {
            observation.invalidate()
            other.makeFirstResponder(nil)
        }
        let revision = studio.sessionRevision
        try await type("3300", in: midHertz, panel, model)

        model.applyEQPreset(.warm, track: "t1")
        await settle(panel)
        #expect(thefts.taken == 10, "the other window took the field editor 10 times")
        #expect(!(panel.firstResponder is NSText), "the field edit ends")
        #expect(try eq(studio) == TrackEQ.Preset.warm.eq && studio.sessionRevision == revision + 2, "two edits")
        try studio.undo()
        #expect(try eq(studio).mid.hertz == 3300, "the typed value is the step before")
        await model.close()
    }
}

/// The Details of a track as the popover shows them: each change of the session draws them again,
/// in a stack with another view of the track, as `EQSection` has them.
struct LiveEQDetails: View {
    let model: SessionWindow
    let track: TrackID

    var body: some View {
        if let current = model.studio?.session.track(track) {
            VStack {
                Text(verbatim: current.name)
                EQDetails(model: model, track: current)
            }
        }
    }
}

/// The count of takes of the other window in `aTypedValueStaysWhenAnotherWindowTakesTheFieldEditor`.
@MainActor private final class Thefts {
    var started = 0
    var taken = 0
}

/// A SwiftUI text field of a window of another suite.
private struct OtherWindowField: View {
    @State private var text = "other"

    var body: some View { TextField(text: $text) { Text(verbatim: "other") }.frame(width: 100) }
}
