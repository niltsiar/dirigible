import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The live form of a selection (decision 0017): the IDs of tracks and clips that the session no longer
/// has give no selection. The fixture has t1 to t4, with A and C on t1, B on t2, and D on t3.
struct StaleSelectionTests {
    let session: Session

    init() throws { session = try GroupGesture().session }

    @Test func removedTracksGiveNoTrack() {
        let stale = Marks(inPoint: 100, outPoint: 200, tracks: ["gone"], tracksByDefault: true)
        #expect(stale.live(in: session) == Marks(inPoint: 100, outPoint: 200), "the points stay")
        #expect(Selection.range(Marks(tracks: ["gone"])).live(in: session) == .none)
        #expect(
            Marks(tracks: ["t1", "gone"], tracksByDefault: true).live(in: session)
                == Marks(tracks: ["t1"], tracksByDefault: true), "a track that is left keeps the default flag")
    }

    @Test func aSetWithNoClipLeftGivesNoSelection() {
        #expect(GroupGesture.clips(["gone"]).live(in: session) == .none)
        let mixed = GroupGesture.clips(["gone", "D"])
        #expect(mixed.live(in: session).selectedClips(in: session).map(\.clip.id) == ["D"])
    }

    /// C3: nil is every clip of the session, and the menu title then says All.
    @Test func autoLevelOfAStaleSelection() {
        func clips(_ selection: Selection) -> Set<ClipID>? { selection.clipsToLevel(in: session) }
        #expect(clips(.range(Marks(tracks: ["gone"]))) == nil, "stale tracks")
        #expect(clips(GroupGesture.clips(["gone"])) == nil, "stale clips")
        #expect(
            clips(.range(Marks(inPoint: 50_000, outPoint: 60_000, tracks: ["gone"]))) == ["A", "B"],
            "stale tracks and a range: the touched clips on every track")
        #expect(clips(.range(Marks(tracks: ["t4"]))) == [], "a live track with no clip")
    }

    /// C3 and C4: each read that takes every track or every clip with no selection drops a stale ID itself.
    @Test(arguments: [Selection.range(Marks(tracks: ["gone"], tracksByDefault: true)), .clips(ClipSet("gone"))])
    func eachReadOfAStaleSelectionIsThatOfNoSelection(stale: Selection) throws {
        let every: Set<TrackID> = ["t1", "t2", "t3", "t4"]
        let split = stale.splitPoints(playhead: 60_000, in: session)
        #expect(split.frames == [60_000] && Set(split.tracks) == every, "Split: \(split.tracks)")
        #expect(stale.files(in: session) == ["fa", "fb"], "Show Clips in Finder")
        #expect(stale.clipsToLevel(in: session) == nil, "Auto Level")
        #expect(
            stale.settingIn(100, in: session) == Marks(inPoint: 100, tracks: every, tracksByDefault: true), "I")
        #expect(
            stale.settingOut(100, in: session) == Marks(outPoint: 100, tracks: every, tracksByDefault: true), "O")
        #expect(
            stale.clickingHeader("t2", command: true, shift: false, in: session) == .range(Marks(tracks: ["t2"])),
            "a Command-click on a header")
        var cut = session
        try cut.splitClips(at: [72_000], on: ["t1", "t2"])
        #expect(stale.rollJoins(to: 73_000, in: cut).count == 2, "Roll Edit to Playhead")
    }

    /// C5: an undo makes the IDs stale, and a redo shows the same selection again.
    @Test func aTrackThatComesBackIsSelectedAgain() throws {
        var redone = session
        try redone.addTrack("t5", name: "T5", layout: .mono)
        let selection = Selection.range(Marks(inPoint: 100, outPoint: 200, tracks: ["t5"]))
        #expect(selection.live(in: session).headerTracks(in: redone) == [], "after the undo")
        #expect(selection.live(in: redone) == selection, "after the redo")
    }

    /// For each set of live and removed tracks, the live form has only live tracks, and the reads that
    /// drop a stale ID give the same result as before.
    @Test func theLiveFormKeepsEachReadThatDropsStaleIDs() {
        let ids: [TrackID] = ["t1", "t3", "t4", "gone", "gone 2"]
        for bits in 0..<(1 << ids.count) {
            let tracks = Set(ids.indices.filter { bits & (1 << $0) != 0 }.map { ids[$0] })
            let selection = Selection.range(Marks(inPoint: 40_000, outPoint: 200_000, tracks: tracks))
            let live = selection.live(in: session)
            #expect(live.marks?.tracks == tracks.subtracting(["gone", "gone 2"]), "\(tracks)")
            #expect(live.headerTracks(in: session) == selection.headerTracks(in: session), "\(tracks)")
            #expect(live.span(in: session) == selection.span(in: session), "\(tracks)")
            #expect(
                live.selectedClips(in: session).map(\.clip.id) == selection.selectedClips(in: session).map(\.clip.id),
                "\(tracks)")
        }
    }
}
