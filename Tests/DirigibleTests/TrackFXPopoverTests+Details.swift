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
            let editor = try await focus(lowCut, in: panel)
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
        let editor = try await focus(lowCut, in: panel)
        editor.insertText("150", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let escape = key(.keyDown, "\u{1b}", code: 53, in: panel)
        let left = FXPopoverAnchorView.panelKey(
            escape, in: panel, attachedTo: nil, play: {}, close: {}, dropDraft: { model.escapedDetails = "t1" })
        await settle(panel)
        #expect(left == nil && lowCut.stringValue.filter(\.isNumber) == "80", "Esc shows the old value")

        _ = try await focus(midHertz, in: panel)
        panel.makeFirstResponder(nil)
        await settle(panel)
        let kept = try eq(studio).highPass?.hertz
        #expect(kept == 80 && studio.sessionRevision == revision, "no edit after Esc")
        #expect(lowCut.stringValue.filter(\.isNumber) == "80", "the field shows 80 Hz")
        await model.close()
    }
}

/// The Details of a track as the popover shows them: each change of the session draws them again,
/// in a stack with another view of the track, as `EQSection` has them.
private struct LiveEQDetails: View {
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
