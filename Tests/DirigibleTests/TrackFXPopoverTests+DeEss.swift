import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The De-ess section of the effects popover (record 0086, criterion C13). The tests call the model
/// methods that the controls call. The on-screen check covers the controls and VoiceOver.
extension TrackFXPopoverTests {
    func deess(_ studio: Studio, _ track: TrackID = "t1") throws -> TrackDeEss {
        try #require(studio.session.track(track)).deess
    }

    /// A de-ess of a whole cut in dB at a frequency in Hz.
    func cut(_ decibels: Int, hertz: Int = 6_000, bypassed: Bool = false) -> TrackDeEss {
        TrackDeEss(DeEss(hertz: hertz, decibels: decibels)!, isBypassed: bypassed)
    }

    /// The switch of an off de-ess starts at the standard value (10 dB at 6,000 Hz). Then it bypasses
    /// and restores the de-ess with its values. Each change is one edit and one undo step. A switch
    /// that does not change the de-ess makes no edit.
    @Test func thePowerSwitchStartsAtTheStandardValueThenBypassesAndRestores() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision

        model.setDeEssPower(false, track: "t1")
        #expect(try deess(studio) == .off && studio.sessionRevision == revision, "off stays off")
        model.setDeEssPower(true, track: "t1")
        #expect(try deess(studio) == cut(10) && studio.sessionRevision == revision + 1, "10 dB at 6,000 Hz")
        model.setDeEssPower(true, track: "t1")
        #expect(studio.sessionRevision == revision + 1, "on again makes no edit")
        model.setDeEssPower(false, track: "t1")
        #expect(try deess(studio) == cut(10, bypassed: true), "bypassed with its values")
        model.setDeEssPower(true, track: "t1")
        #expect(try deess(studio) == cut(10) && studio.sessionRevision == revision + 3, "it plays again")
        try studio.undo()
        #expect(try deess(studio) == cut(10, bypassed: true), "one undo step")
        await model.close()
    }

    /// A drag plays each step with no edit; the release is one edit and ends the preview. A release
    /// at the start value makes no edit. A moved value of an off or bypassed de-ess plays it again
    /// with the new value, and the other value stays.
    @Test func aDeEssDragPreviewsAndItsReleaseIsOneStep() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        for step in [4, 22, 31] { model.previewDeEss(cut(step), track: "t1") }
        let preview = studio.play.deessPreview
        #expect(preview?.track == "t1" && preview?.deess == (cut(31)), "the drag plays its last step")
        #expect(try deess(studio) == .off && studio.sessionRevision == revision, "no edit")

        #expect(model.commitDeEss(cut(31), track: "t1"), "the release edits")
        #expect(studio.play.deessPreview == nil && studio.sessionRevision == revision + 1, "one edit, no preview")
        #expect(try deess(studio) == cut(31))
        try studio.undo()
        #expect(try deess(studio) == .off, "one undo step")

        model.previewDeEss(cut(5), track: "t1")
        #expect(!model.commitDeEss(.off, track: "t1"), "a release at the start value")
        #expect(studio.play.deessPreview == nil && studio.sessionRevision == revision + 2, "no edit")

        model.setDeEss(cut(12, hertz: 8_000, bypassed: true), track: "t1")
        let top = try #require(DeEss.hertzTop(sampleRate: 48_000))
        let moved = try #require(try deess(studio).moved(decibels: 20, top: top))
        #expect(moved == (cut(20, hertz: 8_000)), "a moved value plays the de-ess again, the frequency stays")
        await model.close()
    }

    /// The Frequency slider runs from 2,000 Hz to the smaller of 16,000 Hz and the corner limit of the
    /// session rate: 14,399 Hz at 32 kHz, 16,000 Hz at 48 kHz, and none where no frequency fits. A
    /// value over the top moves to it, and an off de-ess starts at 6,000 Hz or the top.
    @Test func theFrequencyTopFollowsTheSessionRate() throws {
        let tops: [(rate: Int, top: Int?)] = [
            (48_000, 16_000), (44_100, 16_000), (35_556, 16_000), (35_555, 15_999), (32_000, 14_399),
            (22_050, 9_922), (11_025, 4_961), (4_445, 2_000), (4_444, nil),
        ]
        for item in tops {
            #expect(DeEss.hertzTop(sampleRate: item.rate) == item.top, "rate \(item.rate)")
        }
        #expect(TrackDeEss.off.moved(decibels: 10, top: 16_000) == cut(10), "the standard start")
        #expect(TrackDeEss.off.moved(decibels: 10, top: 4_961) == cut(10, hertz: 4_961), "a start under the top")
        let high = cut(20, hertz: 16_000)
        #expect(high.moved(decibels: 25, top: 14_399) == cut(25, hertz: 14_399), "a value over the top")
        #expect(high.moved(hertz: 20_000, top: 14_399) == cut(20, hertz: 14_399), "a typed value over the top")
        #expect(TrackDeEss.off.moved(decibels: 41, top: 16_000) == nil && high.moved(hertz: 1_999, top: 16_000) == nil)
    }

    /// The Details of the De-ess section hold the Frequency slider only when its range has more than one
    /// value: at 4,445 and 4,446 Hz the top is the lowest frequency (2,000 Hz), so the row and the
    /// Details are not shown, and the de-ess keeps its value. Near input: 4,447 Hz shows 2,000 to 2,001.
    @Test func theFrequencySliderNeedsMoreThanOneValue() {
        let tops: [(rate: Int, top: Int?)] = [
            (48_000, 16_000), (22_050, 9_922), (4_447, 2_001), (4_446, nil), (4_445, nil), (4_444, nil),
        ]
        for item in tops {
            #expect(DeEssSection.frequencyTop(sampleRate: item.rate) == item.top, "rate \(item.rate)")
        }
    }

    /// The meter bar runs from 0 to 40 dB; a value past an end stops at it. It reads
    /// `Studio.deessReductions`: the Player value of its track in play, and 0 for a track with no value.
    @Test func theMeterReadsTheDeEssCutOnAZeroToFortyScale() async throws {
        let fractions = [0, 10, 20, 39, 40, 55, -2].map { DeEssMeterReading(decibels: $0).fraction }
        #expect(fractions == [0, 0.25, 0.5, 0.975, 1, 1, 0])
        #expect(DeEssMeterReading(nil, track: "t1") == DeEssMeterReading(decibels: 0))

        let (model, studio) = try await model()
        studio.play.deess = ["t1": 17.5]
        #expect(DeEssMeterReading(studio, track: "t1").decibels == 0, "stopped: no Player value")
        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        #expect(DeEssMeterReading(studio, track: "t1").decibels == 0, "a play start: no value of the last play")
        studio.play.deess = ["t1": 17.5]
        #expect(DeEssMeterReading(studio, track: "t1").decibels == 17.5, "the Player value in play")
        #expect(DeEssMeterReading(studio, track: "t2").decibels == 0, "a track with no value")
        studio.play.compression = ["t2": 9]
        #expect(DeEssMeterReading(studio, track: "t2").decibels == 0, "the compressor value is not the cut")
        studio.play.playback = .stopped

        let en = try stringsTable("en")
        let value: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let reading = DeEssMeterReading(decibels: 17.5)
        #expect(reading.readout(locale: Locale(identifier: "en_US"), value: value) == "17.5 dB")
        #expect(reading.readout(locale: Locale(identifier: "de_DE"), value: value) == "17,5 dB")
        await model.close()
    }

    /// A take turns the de-ess controls off, and a change during it makes no edit and no preview.
    @Test func theDeEssControlsAreOffDuringATake() async throws {
        let (model, studio) = try await model()
        #expect(model.canChangeDeEss("t1") && !model.canChangeDeEss("ghost"))
        studio.transport = .recording(take: 1)
        #expect(!model.canChangeDeEss("t1"), "the de-ess controls are off during a take")
        let revision = studio.sessionRevision
        model.previewDeEss(cut(20), track: "t1")
        model.setDeEssPower(true, track: "t1")
        #expect(!model.setDeEss(cut(20), track: "t1") && !model.commitDeEss(cut(20), track: "t1"))
        #expect(studio.play.deessPreview == nil && studio.sessionRevision == revision, "no edit during a take")
        #expect(try deess(studio) == .off)
        studio.transport = .idle
        #expect(model.canChangeDeEss("t1"))
        model.setDeEssPower(true, track: "t1")
        #expect(try deess(studio) == cut(10), "the same call on an idle studio edits")
        await model.close()
    }

    /// A de-ess is a stage of the `FX` button: it alone turns the button on, a bypassed one with no
    /// other stage that plays gives bypassed, and the tooltip has its line between the EQ and the
    /// compressor lines, in English and Spanish.
    @Test func theFXButtonCountsTheDeEss() throws {
        func track(_ deess: TrackDeEss, compressor: Bool = false) throws -> Track {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.setDeEss(["t1": deess])
            if compressor { try session.setCompressor(["t1": TrackCompressor(amount: try .init(50))]) }
            return try #require(session.track("t1"))
        }
        func state(_ track: Track) -> FXState { FXState(track, sampleRate: 48_000) }
        #expect(try state(track(cut(10))) == .on && state(track(cut(10, bypassed: true))) == .bypassed)
        #expect(try state(track(cut(10, bypassed: true), compressor: true)) == .on)

        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        func help(_ track: Track, _ table: [String: String]) -> String {
            FXState.help(track, sampleRate: 48_000) { table[$0.rawValue] ?? $0.rawValue }
        }
        let option = "Option-click to bypass or restore all effects."
        #expect(try help(track(cut(10)), en) == "EQ off\nDe-ess on\n" + option)
        #expect(
            try help(track(cut(10, bypassed: true), compressor: true), en) == "EQ off\nDe-ess bypassed\nCompressor on\n"
                + option)
        #expect(
            try help(track(cut(10)), es)
                == "EQ desactivado\nDe-esser activado\nOpción-clic para omitir o restaurar todos los efectos.")
    }

    /// A de-ess over the limit of the session rate plays nothing (16,000 Hz at 22,050 Hz, as Import
    /// Session keeps it): the `FX` button counts it as a stage that does not play, and the tooltip
    /// says inactive. Near input: the same de-ess at 48 kHz is on.
    @Test func anInactiveDeEssIsNotOn() throws {
        var session = Session(sampleRate: 22_050)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setDeEss(["t1": cut(40, hertz: 16_000)])
        let track = try #require(session.track("t1"))
        let en = try stringsTable("en")

        let help = FXState.help(track, sampleRate: 22_050) { en[$0.rawValue] ?? $0.rawValue }

        #expect(FXState(track, sampleRate: 22_050) == .bypassed && FXState(track, sampleRate: 48_000) == .on)
        #expect(help == "EQ off\nDe-ess inactive\nOption-click to bypass or restore all effects.")
    }

    /// The over-limit note under the meter adds its own wrapped height and one grid row space (4 pt)
    /// to the popover, and no more: a gap around the note pushed the Details and the Compressor out
    /// of the popover on screen. Near input: the same de-ess at 9,922 Hz plays and shows no note.
    @Test func theOverLimitNoteAddsOnlyItsOwnHeight() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, sampleRate: 22_050)
        let (model, studio) = try await timelineModel(package, app: app)
        func height(hertz: Int) throws -> Double {
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setDeEss(["t1": cut(20, hertz: hertz)])
            }
            return NSHostingView(rootView: TrackFXPopover(model: model, track: "t1")).fittingSize.height
        }
        // 320 pt of popover width less the 12 pt padding on each side.
        let note = NSHostingView(
            rootView: Text(L10n.trackDeEssOverLimit.key).font(.caption)
                .fixedSize(horizontal: false, vertical: true).frame(width: 296)
        ).fittingSize.height

        let (inactive, playing) = (try height(hertz: 12_000), try height(hertz: 9_922))

        #expect(
            abs(inactive - playing - (note + 4)) <= 1, "inactive \(inactive) pt, playing \(playing) pt, note \(note) pt"
        )
        await model.close()
    }

    /// The power switch of an inactive de-ess, bypassed or not, moves its frequency under the top of
    /// the slider, as a slider move does, so the de-ess plays: 40 dB at 9,922 Hz in a 22,050 Hz
    /// session, as one edit.
    @Test func thePowerSwitchMovesAnInactiveDeEssUnderTheTop() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, sampleRate: 22_050)
        let (model, studio) = try await timelineModel(package, app: app)
        for bypassed in [false, true] {
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setDeEss(["t1": cut(40, hertz: 16_000, bypassed: bypassed)])
            }
            let revision = studio.sessionRevision

            model.setDeEssPower(true, track: "t1")

            let moved = try deess(studio)
            #expect(moved == cut(40, hertz: 9_922), "bypassed \(bypassed): \(moved)")
            #expect(studio.sessionRevision == revision + 1, "bypassed \(bypassed): one edit")
        }
        await model.close()
    }

    /// The Option-click bypasses the de-ess with the other stages as one undo step, and the next one
    /// restores each stage. A de-ess that was bypassed alone joins the bypass. A track with only a
    /// de-ess bypasses it.
    @Test func optionClickBypassesTheDeEssWithTheOtherStages() async throws {
        let (model, studio) = try await model()
        let (eq, deess) = (TrackEQ.Preset.voice.eq, cut(14, hertz: 7_000))
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEQ(["t1": eq])
            try session.setDeEss(["t1": deess, "t2": deess])
        }
        let playing = studio.session
        let revision = studio.sessionRevision

        model.toggleFXBypass("t1")
        let bypassed = try #require(studio.session.track("t1"))
        #expect(bypassed.eq.isBypassed && bypassed.deess.isBypassed, "the de-ess joins the bypass")
        #expect(bypassed.deess.value == deess.value && studio.sessionRevision == revision + 1, "one edit")
        model.toggleFXBypass("t1")
        #expect(studio.session == playing && studio.sessionRevision == revision + 2, "each stage plays again")
        try studio.undo()
        #expect(FXState(try #require(studio.session.track("t1")), sampleRate: 48_000) == .bypassed, "one undo step")

        try studio.undo()
        model.setDeEssPower(false, track: "t1")
        model.toggleFXBypass("t1")
        let joined = try #require(studio.session.track("t1"))
        #expect(FXState(joined, sampleRate: 48_000) == .bypassed && joined.eq.isBypassed, "the EQ joins the bypass")
        model.toggleFXBypass("t1")
        #expect(studio.session.track("t1")?.deess == deess, "Option-click turns the de-ess on")

        model.toggleFXBypass("t2")
        #expect(studio.session.track("t2")?.deess == (cut(14, hertz: 7_000, bypassed: true)))
        await model.close()
    }

    /// The controls have a VoiceOver label with the section name, and a value with its unit, in
    /// English and Spanish. The section title is "De-ess".
    @Test func eachDeEssControlHasItsLabelAndValue() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let spanish: (L10n) -> String = { es[$0.rawValue] ?? $0.rawValue }
        #expect(english(.trackDeEssTitle) == "De-ess" && spanish(.trackDeEssTitle) == "De-esser")
        #expect(english(.trackDeEssAmountLabel) == "De-ess amount")
        #expect(english(.trackDeEssFrequencyLabel) == "De-ess frequency")
        #expect(english(.trackDeEssReductionLabel) == "De-ess reduction")
        #expect(spanish(.trackDeEssAmountLabel) == "Cantidad (de-esser)")
        #expect(english(.trackDeEssAmount) == "Amount" && english(.trackDeEssFrequency) == "Frequency")
        #expect(L10n.deessAmount(10, locale: Locale(identifier: "en_US"), text: english) == "10 dB")
        #expect(L10n.deessFrequency(6_000, locale: Locale(identifier: "en_US"), text: english) == "6,000 Hz")
        #expect(L10n.deessFrequency(6_000, locale: Locale(identifier: "de_DE"), text: english) == "6.000 Hz")
    }
}
