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
            model.setDeEssPower(false, track: "t1")
            #expect(try deess(studio) == cut(40, hertz: 9_922, bypassed: true), "bypassed \(bypassed): off")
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
}
