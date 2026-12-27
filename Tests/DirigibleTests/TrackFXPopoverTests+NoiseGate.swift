import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Noise Gate section of the effects popover (record 0088, criterion C13). The tests call the
/// model methods that the controls call. The on-screen check covers the place, the controls, and
/// VoiceOver.
extension TrackFXPopoverTests {
    func noiseGate(_ studio: Studio, _ track: TrackID = "t1") throws -> TrackNoiseGate {
        try #require(studio.session.track(track)).noiseGate
    }

    /// A noise gate of a whole threshold in dBFS and a range in dB.
    func gate(_ threshold: Int, range: Int = 20, bypassed: Bool = false) -> TrackNoiseGate {
        TrackNoiseGate(NoiseGate(threshold: threshold, range: range)!, isBypassed: bypassed)
    }

    /// The switch of an off noise gate starts at the standard value (-55 dBFS, 20 dB). Then it
    /// bypasses and restores the noise gate with its values. Each change is one edit and one undo
    /// step. A switch that does not change the noise gate makes no edit.
    @Test func theNoiseGatePowerSwitchStartsAtTheStandardValueThenBypassesAndRestores() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision

        model.setNoiseGatePower(false, track: "t1")
        #expect(try noiseGate(studio) == .off && studio.sessionRevision == revision, "off stays off")
        model.setNoiseGatePower(true, track: "t1")
        #expect(try noiseGate(studio) == gate(-55) && studio.sessionRevision == revision + 1, "-55 dBFS, 20 dB")
        model.setNoiseGatePower(true, track: "t1")
        #expect(studio.sessionRevision == revision + 1, "on again makes no edit")
        model.setNoiseGatePower(false, track: "t1")
        #expect(try noiseGate(studio) == gate(-55, bypassed: true), "bypassed with its values")
        model.setNoiseGatePower(true, track: "t1")
        #expect(try noiseGate(studio) == gate(-55) && studio.sessionRevision == revision + 3, "it plays again")
        try studio.undo()
        #expect(try noiseGate(studio) == gate(-55, bypassed: true), "one undo step")
        await model.close()
    }

    /// A Threshold or Range move turns on an off or bypassed noise gate (the De-ess rule): an off
    /// noise gate starts from the standard value, and the other value stays. A value outside its range
    /// gives none.
    @Test func aMoveTurnsOnAnOffOrBypassedNoiseGate() {
        #expect(TrackNoiseGate.off.moved(threshold: -40) == gate(-40), "off: the standard range")
        #expect(TrackNoiseGate.off.moved(range: 12) == gate(-55, range: 12), "off: the standard threshold")
        #expect(gate(-30, range: 8, bypassed: true).moved(threshold: -35) == gate(-35, range: 8), "bypassed")
        #expect(gate(-30, range: 8, bypassed: true).moved(range: 9) == gate(-30, range: 9), "bypassed, Range")
        #expect(TrackNoiseGate.off.moved(threshold: -81) == nil && TrackNoiseGate.off.moved(threshold: -19) == nil)
        #expect(TrackNoiseGate.off.moved(range: 0) == nil && TrackNoiseGate.off.moved(range: 21) == nil)
        #expect(NoiseGate.standard.threshold == -55 && NoiseGate.standard.range == 20, "the default")
    }

    /// A take turns the noise gate controls off, and a change during it makes no edit and no preview.
    @Test func theNoiseGateControlsAreOffDuringATake() async throws {
        let (model, studio) = try await model()
        #expect(model.canChangeNoiseGate("t1") && !model.canChangeNoiseGate("ghost"))
        studio.transport = .recording(take: 1)
        #expect(!model.canChangeNoiseGate("t1"), "the noise gate controls are off during a take")
        let revision = studio.sessionRevision
        model.previewNoiseGate(gate(-40), track: "t1")
        model.setNoiseGatePower(true, track: "t1")
        #expect(!model.setNoiseGate(gate(-40), track: "t1") && !model.commitNoiseGate(gate(-40), track: "t1"))
        #expect(studio.play.noiseGatePreview == nil && studio.sessionRevision == revision, "no edit during a take")
        #expect(try noiseGate(studio) == .off)
        studio.transport = .idle
        #expect(model.canChangeNoiseGate("t1"))
        model.setNoiseGatePower(true, track: "t1")
        #expect(try noiseGate(studio) == gate(-55), "the same call on an idle studio edits")
        await model.close()
    }

    /// The Option-click bypasses the noise gate with the other stages as one undo step, and the next
    /// one restores each stage. A noise gate that was bypassed alone joins the bypass. A track with
    /// only a noise gate bypasses it.
    @Test func optionClickBypassesTheNoiseGateWithTheOtherStages() async throws {
        let (model, studio) = try await model()
        let (eq, noise) = (TrackEQ.Preset.voice.eq, gate(-42, range: 14))
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEQ(["t1": eq])
            try session.setNoiseGate(["t1": noise, "t2": noise])
        }
        let playing = studio.session
        let revision = studio.sessionRevision

        model.toggleFXBypass("t1")
        let bypassed = try #require(studio.session.track("t1"))
        #expect(bypassed.eq.isBypassed && bypassed.noiseGate.isBypassed, "the noise gate joins the bypass")
        #expect(bypassed.noiseGate.value == noise.value && studio.sessionRevision == revision + 1, "one edit")
        model.toggleFXBypass("t1")
        #expect(studio.session == playing && studio.sessionRevision == revision + 2, "each stage plays again")
        try studio.undo()
        #expect(FXState(try #require(studio.session.track("t1")), sampleRate: 48_000) == .bypassed, "one undo step")

        try studio.undo()
        model.setNoiseGatePower(false, track: "t1")
        model.toggleFXBypass("t1")
        let joined = try #require(studio.session.track("t1"))
        #expect(FXState(joined, sampleRate: 48_000) == .bypassed && joined.eq.isBypassed, "the EQ joins the bypass")
        model.toggleFXBypass("t1")
        #expect(studio.session.track("t1")?.noiseGate == noise, "Option-click turns the noise gate on")

        model.toggleFXBypass("t2")
        #expect(studio.session.track("t2")?.noiseGate == gate(-42, range: 14, bypassed: true))
        await model.close()
    }
}
