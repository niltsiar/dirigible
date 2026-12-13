import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A control edit of a bypassed EQ is heard (record 0083 D7, criterion C14), as a preset is.
extension TrackFXPopoverTests {
    /// On a bypassed EQ, a slider drag plays the drag value. The slider release, the low cut box, a
    /// Details value, and a shape each play the EQ again with the new value, as one edit.
    @Test func aControlEditOfABypassedEQPlaysTheNewValue() async throws {
        let (model, studio) = try await model()
        let voice = TrackEQ.Preset.voice.eq
        let gain = try #require(TrackEQ.Gain(tenths: 40))
        let (details, shape): (EQDetail, EQDetail) = (.hertz(.mid, 1_500), .shape(.low, peak: true))
        let edits: [(control: String, expected: TrackEQ, edit: (TrackEQ) -> Void)] = [
            ("the slider", voice.setting(gain, of: .mid), { model.commitEQ($0.setting(gain, of: .mid), track: "t1") }),
            ("the low cut box", voice.withHighPass(nil), { _ in model.setHighPass(false, track: "t1") }),
            ("a Details value", try voice.applying(details), { _ in model.changeEQ(details, track: "t1") }),
            ("a shape", try voice.applying(shape), { _ in model.changeEQ(shape, track: "t1") }),
        ]
        for (control, expected, edit) in edits {
            model.applyEQPreset(.voice, track: "t1")
            model.setEQBypassed(true, track: "t1")
            let bypassed = try eq(studio)
            try #require(bypassed.isBypassed && !expected.isBypassed)
            let revision = studio.sessionRevision

            edit(bypassed)
            #expect(try eq(studio) == expected && studio.sessionRevision == revision + 1, "\(control): one edit")
        }

        model.applyEQPreset(.voice, track: "t1")
        model.setEQBypassed(true, track: "t1")
        model.previewEQ(try eq(studio).setting(gain, of: .high), track: "t1")
        let preview = studio.play.eqPreview?.eq
        #expect(preview == voice.setting(gain, of: .high), "a drag on a bypassed EQ plays the drag value")
        await model.close()
    }
}
