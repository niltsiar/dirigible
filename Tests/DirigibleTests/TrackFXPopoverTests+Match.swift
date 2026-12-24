import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import SwiftUI
import Testing

@testable import DirigibleApp

/// The way to Match Voice in the effects popover, and back (criterion C16 of run
/// ui-polish-release-9). SwiftUI fills a menu only when it opens, so the tests host the items of the
/// menu on their own.
extension TrackFXPopoverTests {
    private func match(_ studio: Studio, _ tracks: [TrackID]) throws {
        let voice = try VoiceMatch(
            amount: #require(VoiceMatch.Amount(50)), isBypassed: false, reference: "Host",
            curve: Array(repeating: 2, count: 25), targetPowers: Array(repeating: 1, count: 25))
        try studio.edit(ripple: false) { session throws(SessionError) in
            for track in tracks { try session.setMatch([track: voice]) }
        }
    }

    /// Clicks Remove, the lowest button of the menu items of track `t1`.
    private func remove(_ model: SessionWindow) async throws {
        let items = VStack { MatchItems(model: model, tracks: { ["t1"] }) }.frame(width: 300)
        let host = NSHostingView(rootView: items)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        await settle(window)
        // A hosting view is flipped, so the lowest button has the largest y.
        let buttons = Self.views(host).compactMap { $0 as? NSButton }
            .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
        try #require(buttons.count == 4, "Use as Voice Reference, Match Voice, Bypass, and Remove: \(buttons.count)")
        buttons[3].performClick(nil)
        window.close()
    }

    /// The head of a matched track has a menu button next to the preset menu of the EQ, and Remove
    /// is an item of that menu. Remove is one edit, and the Amount slider goes.
    @Test func aMatchedTrackKeepsItsRemoveCommand() async throws {
        let (model, studio) = try await model()
        try match(studio, ["t1"])
        let (window, host) = await hosted(model)
        let menus = Self.views(host).filter { $0 is NSPopUpButton }.count
        #expect(menus == 2, "the menu of Match Voice and the preset menu: \(menus)")
        let revision = studio.sessionRevision

        try await remove(model)

        await settle(window)
        #expect(studio.session.track("t1")?.match == nil && studio.sessionRevision == revision + 1, "one edit")
        #expect(!sliderLabels(host).contains(EffectValue.matchAmount.label), "the row with no match")
        window.close()
        await model.close()
    }

    /// The items of the popover menu act on its track, also when the header of another track is
    /// selected.
    @Test func theMenuOfThePopoverActsOnItsTrackOnly() async throws {
        let (model, studio) = try await model()
        try match(studio, ["t1", "t2"])
        model.timeline.selection = .range(Marks(tracks: ["t2"]))

        try await remove(model)

        #expect(studio.session.track("t1")?.match == nil, "the track of the popover")
        #expect(studio.session.track("t2")?.match != nil, "the selected track keeps its match")
        await model.close()
    }

    /// With no voice reference the row of a track with no match names the next step. During a voice
    /// read it says so.
    @Test func theRowNamesTheNextStep() throws {
        let en = try stringsTable("en")
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let purpose = "Makes this voice sound like another one"
        #expect(MatchSection.line(hasReference: true, learning: false, text: english) == purpose)
        #expect(
            MatchSection.line(hasReference: false, learning: false, text: english)
                == purpose + ". First choose Use as Voice Reference on a clip.")
        #expect(MatchSection.line(hasReference: false, learning: true, text: english) == "Learning the voice")
    }
}
