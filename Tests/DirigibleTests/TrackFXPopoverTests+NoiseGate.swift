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

    /// A drag plays each step with no edit; the release is one edit and ends the preview. A release
    /// at the start value makes no edit. The drag of an off noise gate turns it on in the preview.
    @Test func aNoiseGateDragPreviewsAndItsReleaseIsOneStep() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        for step in [-70, -41, -38] { model.previewNoiseGate(gate(step), track: "t1") }
        let preview = studio.play.noiseGatePreview
        #expect(preview?.track == "t1" && preview?.gate == gate(-38), "the drag plays its last step")
        #expect(try noiseGate(studio) == .off && studio.sessionRevision == revision, "no edit")

        #expect(model.commitNoiseGate(gate(-38), track: "t1"), "the release edits")
        #expect(studio.play.noiseGatePreview == nil && studio.sessionRevision == revision + 1, "one edit, no preview")
        #expect(try noiseGate(studio) == gate(-38))
        try studio.undo()
        #expect(try noiseGate(studio) == .off, "one undo step")

        model.previewNoiseGate(gate(-60), track: "t1")
        #expect(!model.commitNoiseGate(.off, track: "t1"), "a release at the start value")
        #expect(studio.play.noiseGatePreview == nil && studio.sessionRevision == revision + 2, "no edit")
        await model.close()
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

    /// A noise gate is a stage of the `FX` button: it alone turns the button on, and a bypassed one
    /// with no other stage that plays gives bypassed.
    @Test func theFXButtonCountsTheNoiseGate() throws {
        func state(_ gate: TrackNoiseGate, compressor: Bool = false) throws -> FXState {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.setNoiseGate(["t1": gate])
            if compressor { try session.setCompressor(["t1": TrackCompressor(amount: try .init(50))]) }
            return FXState(try #require(session.track("t1")), sampleRate: 48_000)
        }
        #expect(try state(.off) == .off)
        #expect(try state(gate(-55)) == .on && state(gate(-55, bypassed: true)) == .bypassed)
        #expect(try state(gate(-55, bypassed: true), compressor: true) == .on)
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

    /// The controls have a VoiceOver label with the section name, and a value with its unit, in
    /// English and Spanish. The section title is "Noise Gate" and "Puerta de ruido".
    @Test func eachNoiseGateControlHasItsLabelAndValue() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let spanish: (L10n) -> String = { es[$0.rawValue] ?? $0.rawValue }
        #expect(english(.trackGateTitle) == "Noise Gate" && spanish(.trackGateTitle) == "Puerta de ruido")
        #expect(english(.trackGateThreshold) == "Threshold" && spanish(.trackGateThreshold) == "Umbral")
        #expect(english(.trackGateRange) == "Range" && spanish(.trackGateRange) == "Rango")
        #expect(english(.trackGateThresholdLabel) == "Noise gate threshold")
        #expect(english(.trackGateRangeLabel) == "Noise gate range")
        #expect(english(.trackGateReductionLabel) == "Noise gate reduction")
        #expect(english(.trackGateDetailsLabel) == "Noise gate details")
        #expect(english(.trackGateThresholdHelp) == "Set it just over the noise between words.")
        #expect(L10n.gateThreshold(-55, locale: Locale(identifier: "en_US"), text: english) == "-55 dBFS")
        #expect(L10n.gateRange(20, locale: Locale(identifier: "en_US"), text: english) == "20 dB")
        #expect(L10n.gateRange(12, locale: Locale(identifier: "de_DE"), text: spanish) == "12 dB")
    }
}
