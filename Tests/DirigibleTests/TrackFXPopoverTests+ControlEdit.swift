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

    /// A slider after a typed Mid frequency (gate check G1). The slider ends the Details edit at the
    /// start of a drag, and its mouse-up commits a value of the session EQ.
    @Test func aSliderAfterTypingStoresTheTypedValueAndTheSliderValue() async throws {
        let (model, studio) = try await model()
        let (panel, midHertz) = try await details(model, field: "3000")
        let gain = try #require(TrackEQ.Gain(tenths: 50))
        let revision = studio.sessionRevision
        try await type("3300", in: midHertz, panel, model)

        model.endDetailsEdit("t1")
        model.commitEQ(try eq(studio).setting(gain, of: .mid), track: "t1")
        await settle(panel)
        let set = try eq(studio)
        #expect(set.mid.hertz == 3300 && set.mid.gain == gain && studio.sessionRevision == revision + 2, "two edits")
        #expect(!(panel.firstResponder is NSText), "the field edit ends")
        #expect(midHertz.stringValue.filter(\.isNumber) == "3300", "the field shows 3300 Hz")
        try studio.undo()
        let undone = try eq(studio).mid
        #expect(undone.hertz == 3300 && undone.gain == TrackEQ.Preset.voice.eq.mid.gain, "the typed value is a step")
        await model.close()
    }

    /// A preset after a typed value: the preset is the last edit, and the typed value is the step
    /// before.
    @Test func aPresetAfterTypingIsTheLastEdit() async throws {
        let (model, studio) = try await model()
        let (panel, midHertz) = try await details(model, field: "3000")
        let revision = studio.sessionRevision
        try await type("3300", in: midHertz, panel, model)

        model.applyEQPreset(.warm, track: "t1")
        await settle(panel)
        #expect(!(panel.firstResponder is NSText), "the field edit ends")
        #expect(try eq(studio) == TrackEQ.Preset.warm.eq && studio.sessionRevision == revision + 2, "the preset")
        try studio.undo()
        #expect(try eq(studio).mid.hertz == 3300, "the typed value is the step before")
        await model.close()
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
            ("the power switch", 1500, { model.setEQBypassed(true, track: "t1") }),
            ("the Option-click", 2500, { model.toggleFXBypass("t1") }),
        ]
        for (control, hertz, bypass) in bypasses {
            model.setEQBypassed(false, track: "t1")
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
        model.setEQBypassed(true, track: "t1")
        let set = try eq(studio)
        #expect(set.isBypassed && set.highPass?.hertz == 150 && studio.sessionRevision == revision + 2)
        await model.close()
    }

    /// Esc, then a slider: the typed value goes, and the slider value is the only edit.
    @Test func aSliderAfterEscStoresNoTypedValue() async throws {
        let (model, studio) = try await model()
        let (panel, lowCut) = try await details(model, field: "80")
        let gain = try #require(TrackEQ.Gain(tenths: 50))
        let revision = studio.sessionRevision
        // A field of a parallel suite can take the field editor at an await, and that focus loss
        // stores the typed value. So no await comes between the typed value and Esc.
        let editor = try await focus(lowCut, in: panel, model)
        editor.insertText("150", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try #require(model.detailsDrafts["t1"]?[.highPass] == .highPass(hertz: 150), "150 is a draft at Esc")
        let escape = key(.keyDown, "\u{1b}", code: 53, in: panel)
        _ = FXPopoverAnchorView.panelKey(
            escape, in: panel, attachedTo: nil, play: {}, close: {}, dropDraft: { model.dropDetailsEdit("t1") })
        await settle(panel)

        model.endDetailsEdit("t1")
        model.commitEQ(try eq(studio).setting(gain, of: .mid), track: "t1")
        await settle(panel)
        let set = try eq(studio)
        #expect(set.highPass?.hertz == 80 && set.mid.gain == gain && studio.sessionRevision == revision + 1)
        await model.close()
    }
}
