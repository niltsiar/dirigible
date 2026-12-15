import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Compressor section of the effects popover (record 0084 D7, criterion C14 a). The tests call
/// the model methods that the controls call. The on-screen check covers the controls and VoiceOver.
extension TrackFXPopoverTests {
    func compressor(_ studio: Studio, _ track: TrackID = "t1") throws -> TrackCompressor {
        try #require(studio.session.track(track)).compressor
    }

    /// A compressor of a whole amount in 1 to 100.
    func dial(_ value: Int, bypassed: Bool = false) -> TrackCompressor {
        TrackCompressor(amount: try! TrackCompressor.Amount(value), isBypassed: bypassed)
    }

    /// The switch of an off compressor starts the dial in the middle, the value for speech. Then it
    /// bypasses and restores the compressor with its amount. Each change is one edit and one undo
    /// step. A switch that does not change the compressor makes no edit.
    @Test func thePowerSwitchStartsTheDialInTheMiddleThenBypassesAndRestores() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision

        model.setCompressorPower(false, track: "t1")
        #expect(try compressor(studio) == .off && studio.sessionRevision == revision, "off stays off")
        model.setCompressorPower(true, track: "t1")
        #expect(try compressor(studio) == dial(50) && studio.sessionRevision == revision + 1, "50, one edit")
        model.setCompressorPower(true, track: "t1")
        #expect(studio.sessionRevision == revision + 1, "on again makes no edit")
        model.setCompressorPower(false, track: "t1")
        #expect(try compressor(studio) == dial(50, bypassed: true), "bypassed with its amount")
        model.setCompressorPower(true, track: "t1")
        #expect(try compressor(studio) == dial(50), "it plays again with its amount")
        #expect(studio.sessionRevision == revision + 3)
        try studio.undo()
        #expect(try compressor(studio) == dial(50, bypassed: true), "one undo step")
        await model.close()
    }

    /// A dial drag plays each step with no edit; the release is one edit and ends the preview. A
    /// release at the start value makes no edit. The dial position is a whole amount in 1 to 100.
    @Test func aDialDragPreviewsAndItsReleaseIsOneStep() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        for step in [20, 35, 80] { model.previewCompressor(dial(step), track: "t1") }
        let preview = studio.play.compressorPreview
        #expect(preview?.track == "t1" && preview?.compressor == dial(80), "the drag plays its last step")
        #expect(try compressor(studio) == .off && studio.sessionRevision == revision, "no edit")

        #expect(model.commitCompressor(dial(80), track: "t1"), "the release edits")
        #expect(studio.play.compressorPreview == nil && studio.sessionRevision == revision + 1, "one edit, no preview")
        #expect(try compressor(studio) == dial(80))
        try studio.undo()
        #expect(try compressor(studio) == .off, "one undo step")

        model.previewCompressor(dial(30), track: "t1")
        #expect(!model.commitCompressor(.off, track: "t1"), "a release at the start value")
        #expect(studio.play.compressorPreview == nil && studio.sessionRevision == revision + 2, "no edit")

        let positions: [Double] = [0.4, 1.4, 49.5, 100.4, 250, -3]
        #expect(positions.map { TrackCompressor.Amount.dial($0).value } == [1, 1, 50, 100, 100, 1])
        await model.close()
    }

    /// A value change of a bypassed compressor plays it again with the new amount, as one edit.
    @Test func aDialEditOfABypassedCompressorPlaysTheNewAmount() async throws {
        let (model, studio) = try await model()
        model.setCompressor(dial(50), track: "t1")
        model.setCompressorPower(false, track: "t1")
        let revision = studio.sessionRevision

        #expect(model.commitCompressor(dial(65), track: "t1"))
        #expect(try compressor(studio) == dial(65) && studio.sessionRevision == revision + 1, "one edit")
        model.setCompressorPower(false, track: "t1")
        model.previewCompressor(dial(70), track: "t1")
        #expect(studio.play.compressorPreview?.compressor == dial(70), "a drag plays the drag value")
        await model.close()
    }

    /// A take turns the compressor controls off, and a change during it makes no edit and no preview.
    @Test func theCompressorControlsAreOffDuringATake() async throws {
        let (model, studio) = try await model()
        #expect(model.canChangeCompressor("t1") && !model.canChangeCompressor("ghost"))
        studio.transport = .recording(take: 1)
        #expect(!model.canChangeCompressor("t1"), "the compressor controls are off during a take")
        let revision = studio.sessionRevision
        model.previewCompressor(dial(60), track: "t1")
        model.setCompressorPower(true, track: "t1")
        #expect(!model.setCompressor(dial(60), track: "t1") && !model.commitCompressor(dial(60), track: "t1"))
        #expect(studio.play.compressorPreview == nil && studio.sessionRevision == revision, "no edit during a take")
        #expect(try compressor(studio) == .off)
        studio.transport = .idle
        #expect(model.canChangeCompressor("t1"))
        model.setCompressorPower(true, track: "t1")
        #expect(try compressor(studio) == dial(50), "the same call on an idle studio edits")
        await model.close()
    }

    /// The dial has a VoiceOver label and a value with no unit, and the section has a title, in
    /// English and Spanish. The Compression label is the dial of the panel verdict.
    @Test func theDialHasItsVoiceOverLabelAndValue() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let spanish: (L10n) -> String = { es[$0.rawValue] ?? $0.rawValue }
        #expect(english(.trackCompressorTitle) == "Compressor" && english(.trackCompressorDial) == "Compression")
        #expect(spanish(.trackCompressorTitle) == "Compresor" && spanish(.trackCompressorDial) == "Compresión")
        let amount = try TrackCompressor.Amount(50)
        #expect(L10n.compressorValue(amount, text: english) == "50 of 100")
        #expect(L10n.compressorValue(amount, text: spanish) == "50 de 100")
    }
}
