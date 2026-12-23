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
        let session = try bleedSession(tracks)
        return ReduceBleedDraft(clips: clips, in: session, map: TakeMap(session, recordings: [:]))
    }

    /// `bleedSession` with take 1 and its take map: the clip `take1-mic` of a take file on `mic`, and a
    /// take file on `room` with the capture of an app and on `call` with the capture of a device. The
    /// routes stay those of `bleedSession`, as after a route change of both tracks.
    func takeSession() throws -> (Session, TakeMap) {
        var session = try bleedSession()
        let start: UInt64 = 1_000_000_000_000
        let tracks = ["mic", "room", "call"]
        for (track, uid) in zip(tracks, ["usb", appUID("us.zoom.xos"), "usb2"]) {
            let id = "take1-\(track)"
            try session.addCapture(
                Capture(
                    id: CaptureID(id), deviceUID: uid, deviceName: uid, hostTimeNanos: start, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
            try session.addFile(
                AudioFile(id: FileID(id), path: "\(id).wav", layout: .mono, length: 48_000, capture: CaptureID(id)))
            try session.place(
                Clip(id: ClipID(id), file: FileID(id), start: 10_000, offset: 0, length: 48_000), on: TrackID(track))
        }
        let recording = Recording(
            take: 1, playheadFrame: 0, takeStartHostTimeNanos: start, armedTracks: tracks.map { TrackID($0) })
        let anchors = Dictionary(uniqueKeysWithValues: tracks.map { (CaptureID("take1-\($0)"), recording) })
        return (session, TakeMap(session, recordings: anchors))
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

    /// C15 and C19, code gate 1 item 8: a reference whose take file recorded a device shows the caption
    /// and no fault, so no alert; one whose take file recorded an app shows none. The capture decides,
    /// as in the command and the tool, not the route of the track now: `call` is an app track now and
    /// `room` a device track. Fail: a caption that follows the route.
    @Test func deviceCaptionFollowsTheCapture() throws {
        let (session, map) = try takeSession()
        var draft = ReduceBleedDraft(clips: ["take1-mic"], in: session, map: map)
        #expect(draft.reference == "call" && draft.showsDeviceCaption)
        #expect(draft.staticFault == nil && draft.canPreview && draft.canApply)
        draft.select("room")
        #expect(!draft.showsDeviceCaption)
        let stored = try #require(Debleed(reference: "call", decibels: 10, files: ["take1-call"]))
        #expect(stored.hasDeviceReference(in: session), "the command decides alike")
    }

    /// C19: a static fault turns Preview and Reduce Bleed off and gives one grey line: clips on two
    /// tracks, a reference with no recording of the take or with only the recording of the clip, a clip
    /// with no take time, and a file fault. A request with no fault turns both on and gives no line (near
    /// input), and so does a new choice of the reference. Fail: buttons that stay on with a fault.
    @Test func staticFaultDisablesButtons() throws {
        let clean = try draft()
        #expect(clean.staticFault == nil && clean.canPreview && clean.canApply)

        let mixed = try draft(clips: ["c1", "c3"])
        #expect(mixed.staticFault == .sheetDebleedOneTrack && !mixed.canPreview && !mixed.canApply)

        let faults: [(DebleedRefusal, L10n)] = [
            (.noReferenceTake(take: 2), .sheetDebleedNoReferenceTake), (.noTakeTime(clip: "c1"), .sheetDebleedNoTake),
            (.media(file: "f1", fault: .missing), .sheetDebleedMedia), (.ownTrack(clip: "c1"), .sheetDebleedPick),
            (.severalTracks, .sheetDebleedOneTrack), (.ownRecording(clip: "c1"), .sheetDebleedOwnRecording),
        ]
        for (refusal, line) in faults {
            var draft = try self.draft()
            draft.refusal = refusal
            #expect(draft.staticFault == line && draft.finding == nil, "\(refusal)")
            #expect(!draft.canPreview && !draft.canApply, "\(refusal)")
            draft.select("room")
            #expect(draft.staticFault == nil && draft.canPreview && draft.canApply, "\(refusal): a new reference")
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
