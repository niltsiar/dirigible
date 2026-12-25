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

    /// The menu items of the Match Voice section of track `t1` as buttons in a window, from the top to
    /// the bottom.
    private func menuButtons(_ model: SessionWindow) async throws -> (NSWindow, [NSButton]) {
        let track = try #require(model.studio?.session.track("t1"))
        let items = VStack { MatchSection(model: model, track: track).items }.frame(width: 300)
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
        return (window, buttons)
    }

    private func remove(_ model: SessionWindow) async throws {
        let (window, buttons) = try await menuButtons(model)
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

    /// Use as Voice Reference takes only a clip of the track of the popover. With a clip of another
    /// track selected, the item is off and sets no reference.
    @Test func theMenuOfThePopoverTakesOnlyAClipOfItsTrack() async throws {
        let (model, _) = try await model()
        let clips: [(id: ClipID, taken: Bool)] = [("c2", false), ("c1", true)]
        for (id, taken) in clips {
            model.timeline.selection = .clips(ClipSet(id))
            #expect(model.isOn(.useAsVoiceReference), "\(id): the item of the Track menu is on")
            let (window, buttons) = try await menuButtons(model)
            #expect(buttons[0].isEnabled == taken, "\(id): the item of the popover")
            buttons[0].performClick(nil)
            #expect(model.voiceReference?.clip == (taken ? id : nil), "\(id): the reference")
            window.close()
        }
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

    /// A typed Details value is an edit of its own before the bypass and the removal of a match, so the
    /// first undo takes back the match command.
    @Test func aMatchCommandComesAfterATypedValue() async throws {
        let (model, studio) = try await model()
        try match(studio, ["t1"])
        for (hertz, removes) in [(110, false), (120, true)] {
            model.detailsDrafts["t1"] = [.highPass: .highPass(hertz: hertz)]
            if removes {
                model.removeMatch(tracks: ["t1"])
            } else {
                model.setMatchBypassed(true, tracks: ["t1"])
            }
            try studio.undo()
            let track = try #require(studio.session.track("t1"))
            #expect(track.match?.isBypassed == false && track.eq.highPass?.hertz == hertz, "\(hertz) Hz stays")
        }
        await model.close()
    }
}
