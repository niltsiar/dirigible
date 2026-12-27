import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// An EQ control edit after a typed Details value (record 0083 D7, criterion C14): the typed value
/// is its own edit first, the field edit ends, and then the control edit wins. Esc drops the value.
extension TrackFXPopoverTests {
    /// Types `text` in `field` and keeps the field edit open, as before a click on a control.
    func type(_ text: String, in field: NSTextField, _ panel: NSWindow, _ model: SessionWindow) async throws {
        let editor = try await focus(field, in: panel, model)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await settle(panel)
    }

    /// The Low cut box off after a typed low cut frequency: the low cut stays off after a later focus
    /// loss, and the typed value is the step before.
    @Test func theLowCutBoxOffAfterTypingEndsWithTheLowCutOff() async throws {
        let (model, studio) = try await model()
        let (panel, lowCut) = try await details(model, field: "80")
        let revision = studio.sessionRevision
        try await type("150", in: lowCut, panel, model)

        model.setHighPass(false, track: "t1")
        await settle(panel)
        #expect(!(panel.firstResponder is NSText), "the field edit ends")
        panel.makeFirstResponder(nil)
        await settle(panel)
        #expect(try eq(studio).highPass == nil && studio.sessionRevision == revision + 2, "the low cut is off")
        try studio.undo()
        #expect(try eq(studio).highPass?.hertz == 150, "the typed value is the step before")
        await model.close()
    }

    /// The EQ power switch and the Option-click of `FX` after a typed value: the EQ ends bypassed and
    /// keeps the typed value, also after a later focus loss.
    @Test func aBypassAfterTypingEndsBypassedWithTheTypedValue() async throws {
        let (model, studio) = try await model()
        let (panel, midHertz) = try await details(model, field: "3000")
        let bypasses: [(control: String, hertz: Int, bypass: () -> Void)] = [
            ("the power switch", 1500, { model.setEQPower(false, track: "t1") }),
            ("the Option-click", 2500, { model.toggleFXBypass("t1") }),
        ]
        for (control, hertz, bypass) in bypasses {
            model.setEQPower(true, track: "t1")
            let revision = studio.sessionRevision
            try await type(String(hertz), in: midHertz, panel, model)

            bypass()
            await settle(panel)
            #expect(!(panel.firstResponder is NSText), "\(control): the field edit ends")
            panel.makeFirstResponder(nil)
            await settle(panel)
            let set = try eq(studio)
            let edits = studio.sessionRevision - revision
            #expect(set.isBypassed && set.mid.hertz == hertz && edits == 2, "\(control): bypassed with the value")
        }
        await model.close()
    }

    /// The Details go away with a typed value (Details closed, the popover closed): the typed value is
    /// one edit, and no draft stays for a later control edit.
    @Test func theDetailsGoingAwayKeepTheTypedValue() async throws {
        let (model, studio) = try await model()
        let (panel, lowCut) = try await details(model, field: "80")
        let revision = studio.sessionRevision
        try await type("150", in: lowCut, panel, model)

        panel.contentView = NSView()
        await settle(panel)
        #expect(try eq(studio).highPass?.hertz == 150 && studio.sessionRevision == revision + 1, "one edit")
        model.setEQPower(false, track: "t1")
        let set = try eq(studio)
        #expect(set.isBypassed && set.highPass?.hertz == 150 && studio.sessionRevision == revision + 2)
        await model.close()
    }
}
