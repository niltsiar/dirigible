import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The clips that the Reduce Bleed sheet takes from a selection (decision 0087 D8, criterion C20),
/// on the session of `bleedSession`: `mic` holds c1 (frames 0 to 1000) and c2 (2000 to 3000), `room`
/// holds c3, and `call` holds c4.
struct ReduceBleedSelectionTests {
    let session: Session

    init() throws { session = try bleedSession() }

    func set(_ ids: ClipID...) -> Selection { ClipSet(Set(ids)).map { .clips($0) } ?? .none }

    func sheet(_ selection: Selection, in session: Session? = nil) -> ReduceBleedDraft? {
        let session = session ?? self.session
        return ReduceBleedDraft(selection: selection, in: session, map: TakeMap(session, recordings: [:]))
    }

    /// C20: two clips of one track and a range that touches part of a clip enable the sheet, and the
    /// range takes the whole clip. Fail: a range that takes no clip or only the frames it covers.
    @Test func clipsOfOneTrackEnableTheSheet() throws {
        let cases: [(String, Selection, [ClipID])] = [
            ("one clip", set("c1"), ["c1"]), ("two clips of one track", set("c2", "c1"), ["c1", "c2"]),
            ("a range inside a clip", .range(Marks(inPoint: 200, outPoint: 400, tracks: ["mic"])), ["c1"]),
            (
                "a range over the end of a clip", .range(Marks(inPoint: 500, outPoint: 2_500, tracks: ["mic"])),
                ["c1", "c2"]
            ),
            ("a track", .range(Marks(tracks: ["mic"])), ["c1", "c2"]),
        ]
        for (name, selection, clips) in cases {
            let draft = try #require(sheet(selection), "\(name)")
            #expect(draft.clips == clips && draft.staticFault == nil && draft.canApply, "\(name): \(draft.clips)")
        }
    }

    /// C20: clips on two or more tracks, also a range over all tracks, give the line "Select clips on
    /// one track." and turn both buttons off. Fail: a sheet that takes the clips of two tracks.
    @Test func clipsOfTwoTracksGiveTheFault() throws {
        let table = try stringsTable("en")
        let cases: [(String, Selection)] = [
            ("two clips", set("c1", "c3")), ("a range over all tracks", .range(Marks(inPoint: 0, outPoint: 3_000))),
            ("two tracks", .range(Marks(tracks: ["mic", "room"]))),
        ]
        for (name, selection) in cases {
            let draft = try #require(sheet(selection), "\(name)")
            #expect(draft.staticFault == .sheetDebleedOneTrack && !draft.canPreview && !draft.canApply, "\(name)")
            #expect(draft.staticFault.flatMap { table[$0.rawValue] } == "Select clips on one track.")
        }
    }

    /// C15: a clip on an app track or a music track is no clip of the sheet: a selection that holds one
    /// of those and a mic clip gives the mic clip only, and one that holds only those gives no sheet.
    /// Fail: a sheet on an app clip.
    @Test func appAndMusicClipsAreLeftOut() throws {
        var music = session
        try music.setRole(.music, tracks: ["room"])
        func clips(_ selection: Selection) -> [ClipID]? {
            sheet(selection, in: music)?.clips
        }
        #expect(clips(set("c1", "c4")) == ["c1"], "an app clip")
        #expect(clips(set("c1", "c3")) == ["c1"], "a music clip")
        #expect(clips(.range(Marks(inPoint: 0, outPoint: 3_000))) == ["c1", "c2"], "a range over all tracks")
        #expect(clips(set("c4")) == nil && clips(set("c3")) == nil && clips(set("c3", "c4")) == nil)
        #expect(clips(.range(Marks(tracks: ["call"]))) == nil)
    }

    /// Code gate 1 item 10: the sheet takes a clip exactly when the render of a debleed accepts its track
    /// role, so Apply never ends in the role refusal. Fail: a sheet on a clip of an effects track.
    @Test(arguments: [nil, .dialogue, .music, .effects] as [Track.Role?])
    func sheetTakesTheClipsThatTheRenderAccepts(role: Track.Role?) throws {
        var roles = session
        try roles.setRole(role, tracks: ["room"])
        let debleed = Treatment(.debleed(try #require(Debleed(reference: "call", decibels: 10, files: ["f1"]))))
        let renders = (try? debleed.checkRoles(of: ["c3"], in: roles)) != nil
        #expect(renders == (role != .music && role != .effects))
        #expect((sheet(set("c3"), in: roles) != nil) == renders)
        #expect(sheet(set("c1", "c3"), in: roles)?.clips == (renders ? ["c1", "c3"] : ["c1"]))
    }

    /// C20: no selection and a range with no clip give no sheet. Fail: a sheet with no clip.
    @Test func noClipGivesNoSheet() {
        #expect(sheet(.none) == nil)
        #expect(sheet(.range(Marks(inPoint: 20_000, outPoint: 20_010, tracks: ["mic"]))) == nil)
    }

    /// C9 b of the release-9-hardening run: the menu item, which makes no draft, takes a clip exactly when
    /// the sheet opens, and it takes the clips of the sheet. Fail: an item that is on with no sheet.
    @Test func theItemTestAgreesWithTheDraft() throws {
        var music = session
        try music.setRole(.music, tracks: ["room"])
        let selections: [(String, Selection, opens: Bool)] = [
            ("no selection", .none, false), ("one clip", set("c1"), true), ("two clips", set("c2", "c1"), true),
            ("a music clip", set("c3"), false), ("an app clip", set("c4"), false),
            ("a music clip and an app clip", set("c3", "c4"), false),
            ("a mic clip and an app clip", set("c1", "c4"), true),
            ("a range inside a clip", .range(Marks(inPoint: 200, outPoint: 400, tracks: ["mic"])), true),
            ("a range past the clips", .range(Marks(inPoint: 20_000, outPoint: 20_010, tracks: ["mic"])), false),
            ("a range over all tracks", .range(Marks(inPoint: 0, outPoint: 3_000)), true),
            ("the mic track", .range(Marks(tracks: ["mic"])), true),
            ("the app track", .range(Marks(tracks: ["call"])), false),
        ]
        for (name, selection, opens) in selections {
            let taken = ReduceBleedDraft.takes(selection, in: music)
            let draft = sheet(selection, in: music)
            #expect(!taken.isEmpty == opens && (draft != nil) == opens, "\(name)")
            #expect(taken == (draft?.clips ?? []), "\(name): \(taken)")
        }
    }
}
