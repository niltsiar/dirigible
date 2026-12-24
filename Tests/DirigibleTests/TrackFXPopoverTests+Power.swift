import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The power switches of the effects popover (criterion C10 of run ui-polish-release-9).
extension TrackFXPopoverTests {
    /// The EQ switch starts a flat EQ with the Voice preset as one edit and one undo step. A bypassed
    /// EQ keeps its values. Off on a flat EQ and a switch in a take make no edit.
    @Test func thePowerSwitchOfAFlatEQStartsTheVoicePreset() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        model.setEQPower(false, track: "t1")
        #expect(try eq(studio) == .flat && studio.sessionRevision == revision, "off on a flat EQ")
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == TrackEQ.Preset.voice.eq && studio.sessionRevision == revision + 1, "one edit")
        try studio.undo()
        #expect(try eq(studio) == .flat, "one undo step")

        let warm = TrackEQ.Preset.warm.eq
        model.applyEQPreset(.warm, track: "t1")
        model.setEQPower(false, track: "t1")
        #expect(try eq(studio) == warm.bypassed(true), "off bypasses")
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == warm, "a bypassed EQ keeps its values")

        model.applyEQPreset(.flat, track: "t1")
        studio.transport = .recording(take: 1)
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == .flat, "no edit during a take")
        studio.transport = .idle
        await model.close()
    }

    /// The main switch is off limits with no effect in use and during a take. It acts from the first
    /// used effect on, also when that effect is bypassed.
    @Test func theMainSwitchNeedsAUsedEffect() async throws {
        let (model, studio) = try await model()
        #expect(!model.canBypassFX("t1"), "a track with no effect")
        #expect(!model.canBypassFX("ghost"), "no track")
        model.applyEQPreset(.voice, track: "t1")
        #expect(model.canBypassFX("t1"), "one used effect")
        model.toggleFXBypass("t1")
        #expect(model.canBypassFX("t1"), "one bypassed effect")
        studio.transport = .recording(take: 1)
        #expect(!model.canBypassFX("t1"), "during a take")
        studio.transport = .idle
        model.applyEQPreset(.flat, track: "t1")
        #expect(!model.canBypassFX("t1"), "Flat removes the effect")
        await model.close()
    }
}
