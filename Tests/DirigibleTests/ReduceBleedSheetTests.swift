import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The session of the Reduce Bleed tests, with the tracks in the order `tracks` gives. The device track
/// `mic` holds `c1` and `c2`. Each other track holds one clip, `c<n>` with n its index plus 2. A track
/// whose name starts with `call` is routed to an app.
func bleedSession(_ tracks: [String] = ["mic", "room", "call"]) throws -> Session {
    var session = Session(sampleRate: 48_000)
    try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: Frames(480_000)))
    for (index, track) in tracks.enumerated() {
        try session.addTrack(TrackID(track), name: track.capitalized, layout: .mono)
        let device = Route.device(uid: "d-\(track)", channels: .mono(1))
        try session.setRoute(track.hasPrefix("call") ? .app(bundleID: "us.zoom.xos") : device, track: TrackID(track))
        let ids = track == "mic" ? ["c1", "c2"] : ["c\(index + 2)"]
        for (number, id) in ids.enumerated() {
            try session.place(
                Clip(id: ClipID(id), file: "f1", start: Frames(number * 2_000), offset: 0, length: 1_000),
                on: TrackID(track))
        }
    }
    return session
}

/// The Reduce Bleed sheet model (decision 0087 D8, criteria C15, C19, and C20): the Reference popup,
/// the Strength, the device caption, and the lines that say why Preview and Reduce Bleed are off or
/// what a Preview found.
struct ReduceBleedSheetTests {
    func draft(_ tracks: [String] = ["mic", "room", "call"], clips: [ClipID] = ["c1"]) throws -> ReduceBleedDraft {
        ReduceBleedDraft(clips: clips, in: try bleedSession(tracks))
    }

    /// C15: the popup lists app tracks first, then the other tracks, never the track of the clip; the
    /// one app track is preselected. With two app tracks or none, nothing is preselected and the grey
    /// line asks for a choice (with no other track, it says so). Fail: a popup in session order, the
    /// track of the clip in it, and a preselected device track.
    @Test func popupOrderAndPreselection() throws {
        let one = try draft(["mic", "room", "call"])
        #expect(one.references.map(\.track) == ["call", "room"], "\(one.references)")
        #expect(one.references.map(\.isApp) == [true, false])
        #expect(one.reference == "call" && one.staticFault == nil)

        let two = try draft(["mic", "call", "room", "call2"])
        #expect(two.references.map(\.track) == ["call", "call2", "room"], "\(two.references)")
        #expect(two.reference == nil && two.staticFault == .sheetDebleedPick)

        let none = try draft(["mic", "room"])
        #expect(none.references.map(\.track) == ["room"] && none.reference == nil)
        #expect(none.staticFault == .sheetDebleedPick)

        let alone = try draft(["mic"])
        #expect(alone.references.isEmpty && alone.staticFault == .sheetDebleedNoReference)
        #expect(!alone.canPreview && !alone.canApply)
    }

    /// C15: the Strength starts at 10 and takes a whole dB from 0 to 20; the request names the
    /// reference and the Strength, and no request has a Strength outside the range. Fail: a default of
    /// 0, a range that stops at 12, and a request with no reference.
    @Test func sliderRangeAndDefault() throws {
        var draft = try self.draft()
        #expect(draft.strength == 10 && ReduceBleedDraft.strengths == 0...20)
        #expect(draft.request == ClipRenderRequest([.debleed(reference: "call", decibels: 10)]))
        draft.strength = 20
        #expect(draft.request == ClipRenderRequest([.debleed(reference: "call", decibels: 20)]))
        draft.strength = 0
        #expect(draft.request == ClipRenderRequest([.debleed(reference: "call", decibels: 0)]))
        draft.strength = 21
        #expect(draft.request == nil)
        #expect(draft.previewClip == "c1")
    }

    /// C15: a device track as the reference shows the caption and no fault, so no alert; an app track
    /// shows no caption. Fail: a caption on an app track, and a device track that turns the buttons off.
    @Test func deviceCaptionShowsForADeviceReference() throws {
        var draft = try self.draft()
        #expect(!draft.showsDeviceCaption)
        draft.select("room")
        #expect(draft.showsDeviceCaption && draft.staticFault == nil && draft.canPreview && draft.canApply)
        draft.select("call")
        #expect(!draft.showsDeviceCaption)
    }

    /// C19: a static fault turns Preview and Reduce Bleed off and gives one grey line: clips on two
    /// tracks, a reference with no recording of the take, a clip with no take time, and a file fault.
    /// A request with no fault turns both on and gives no line (near input). Fail: buttons that stay
    /// on with a fault.
    @Test func staticFaultDisablesButtons() throws {
        let clean = try draft()
        #expect(clean.staticFault == nil && clean.canPreview && clean.canApply)

        let mixed = try draft(clips: ["c1", "c3"])
        #expect(mixed.staticFault == .sheetDebleedOneTrack && !mixed.canPreview && !mixed.canApply)

        let faults: [(DebleedRefusal, L10n)] = [
            (.noReferenceTake(take: 2), .sheetDebleedNoReferenceTake), (.noTakeTime(clip: "c1"), .sheetDebleedNoTake),
            (.media(file: "f1", fault: .missing), .sheetDebleedMedia), (.ownTrack(clip: "c1"), .sheetDebleedPick),
            (.severalTracks, .sheetDebleedOneTrack),
        ]
        for (refusal, line) in faults {
            var draft = try self.draft()
            draft.refusal = refusal
            #expect(draft.staticFault == line && draft.finding == nil, "\(refusal)")
            #expect(!draft.canPreview && !draft.canApply, "\(refusal)")
        }
    }

    /// C19: a finding of the alignment shows in the sheet after a Preview, and it leaves both buttons
    /// on; a new choice of the reference removes it. Fail: a finding that turns Reduce Bleed off, and
    /// one that stays after another track is chosen.
    @Test func findingShowsAfterPreview() throws {
        var draft = try self.draft()
        #expect(draft.finding == nil)
        let findings: [(DebleedRefusal, L10n)] = [
            (.noBleed, .sheetDebleedNoBleed), (.noDriftFit, .sheetDebleedDrift),
            (.deviceLead(track: "room"), .sheetDebleedHost),
            (.skipped(clip: "c1", reason: .noPair), .debleedNoGuestOne),
            (.skipped(clip: "c1", reason: .overlap), .debleedOverlapOne),
        ]
        for (refusal, line) in findings {
            draft.refusal = refusal
            #expect(draft.finding == line && draft.staticFault == nil, "\(refusal)")
            #expect(draft.canPreview && draft.canApply, "\(refusal)")
        }
        draft.select("room")
        #expect(draft.refusal == nil && draft.finding == nil)
        draft.refusal = .noBleed
        draft.strength = 12
        #expect(draft.finding == .sheetDebleedNoBleed, "a Strength change keeps the finding")
    }

    /// C15: the title names the clip count. Fail: a title with no count.
    @Test func titleNamesTheClipCount() throws {
        let table = try stringsTable("en")
        func title(_ clips: [ClipID]) throws -> String {
            try draft(clips: clips).title { table[$0.rawValue] ?? $0.rawValue }
        }
        #expect(try title(["c1"]) == "Reduce Bleed for 1 Clip")
        #expect(try title(["c1", "c2"]) == "Reduce Bleed for 2 Clips")
    }
}
