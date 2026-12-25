import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Multi-clip-selection C11 to C13: the edits on a clip set (decision 0038). The set {A on t1 at
/// 0 ..< 48,000, B on t2 at 96,000 ..< 144,000}; C (not in the set) on t1 at 48,000 ..< 96,000
/// joins A. Files fa, fb, fc are mono and 480,000 frames long; t3 is empty.
struct SelectionClipEditTests {
    let session: Session
    let set: Selection

    init() throws {
        var session = Session(sampleRate: 48_000)
        for id in ["fa", "fb", "fc"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 480_000))
        }
        for n in 1...3 { try session.addTrack(TrackID("t\(n)"), name: "T\(n)", layout: .mono) }
        try session.place(Clip(id: "A", file: "fa", start: 0, offset: 0, length: 48_000), on: "t1")
        try session.place(Clip(id: "C", file: "fc", start: 48_000, offset: 48_000, length: 48_000), on: "t1")
        try session.place(Clip(id: "B", file: "fb", start: 96_000, offset: 0, length: 48_000), on: "t2")
        self.session = session
        set = GroupGesture.clips(["A", "B"])
    }

    func ids(_ session: Session?) -> [ClipID] { session?.tracks.flatMap { $0.clips.map(\.id) } ?? [] }

    /// C11a and C12. Control: a Delete of the hull range (0 ..< 144,000 on t1 and t2) removes C.
    @Test func aDeleteOfAClipSetKeepsAnUnselectedClip() throws {
        #expect(ids(try set.deleted(session)) == ["C"])
        #expect(set.marks == nil, "no hull reaches a range edit")
        var hull = session
        try hull.clear(0..<144_000, on: ["t1", "t2"])
        #expect(ids(hull) == [], "the control loses C")
        #expect(try Selection.none.deleted(session) == nil, "no selection, no edit")
    }

    /// C11b: Command-F on each per-track run of joined set clips, as a range that holds the run
    /// whole: a 20 ms crossfade at a join of two set clips, the standard fades at the free edges,
    /// and no fade at a join with a clip that is not in the set.
    @Test func commandFFadesEachRunOfTheSet() throws {
        let fadedAB = try #require(try set.faded(session))
        #expect(fadedAB.clip("A")?.clip.fades == Fades(fadeIn: 24_000, fadeOut: 0), "A joins C at its end")
        #expect(fadedAB.clip("B")?.clip.fades == Fades(fadeIn: 24_000, fadeOut: 24_000))
        #expect(fadedAB.clip("C")?.clip.fades == .zero)
        let fadedABC = try #require(try GroupGesture.clips(["A", "B", "C"]).faded(session))
        #expect(fadedABC.clip("A")?.clip.crossfades == Crossfades(start: 0, end: 960))
        #expect(fadedABC.clip("C")?.clip.fades.fadeOut == 24_000)
        #expect(try GroupGesture.clips(["gone"]).faded(session) == nil)
    }

    /// C11c: Auto Level and the inspector take exactly the set clips.
    @Test func autoLevelAndTheInspectorTakeTheSetClips() throws {
        var session = session
        try session.setGain(Gain(dB: -6)!, clip: "B")
        #expect(set.clipsToLevel(in: session) == ["A", "B"])
        #expect(GroupGesture.clips(["gone"]).clipsToLevel(in: session) == [], "a stale set is a selection with no clip")
        let inspection = try #require(ClipInspection(selection: set, session: session))
        #expect(inspection.clips == ["A", "B"] && inspection.gain == .mixed)
    }

    /// C11d: Nudge moves the set clips, and the set stays. The start stops at 0.
    @Test func nudgeMovesTheSetAndKeepsIt() throws {
        let right = try #require(set.nudge(by: 480, in: session))
        #expect(right.clips == ["A", "B"] && right.offset == 480 && right.selection == set)
        #expect(set.nudge(by: -480, in: session) == nil, "A is at 0")
    }

    /// C11f, C11g, C11j: Paste and Insert target the first track of the set; Split cuts at the
    /// playhead only the set clips that hold it; Zoom to Selection fits the span of the set.
    @Test func pasteSplitAndZoomTargets() throws {
        let excerpt = try session.excerpt(of: 0..<48_000, on: ["t1", "t2"])
        #expect(set.pasteTracks(for: excerpt, in: session) == ["t1", "t2"])
        #expect(GroupGesture.clips(["B"]).pasteTracks(for: excerpt, in: session) == ["t2", "t3"])
        #expect(set.splitPoints(playhead: 24_000, in: session).tracks == ["t1"])
        #expect(set.splitPoints(playhead: 60_000, in: session).tracks == [], "C holds it; C is not in the set")
        #expect(set.span(in: session) == 0..<144_000)
    }

    /// Code gate 1 nit 2: a set clip whose start is at the playhead does not pick its track, as
    /// `ClipLane.index(cutting:)` decides. Control: a frame inside B picks t2.
    @Test func aSetClipThatStartsAtThePlayheadIsNoSplitTrack() {
        #expect(set.splitPoints(playhead: 0, in: session).tracks == [], "A starts at 0")
        #expect(set.splitPoints(playhead: 96_000, in: session).tracks == [], "B starts at 96,000")
        #expect(set.splitPoints(playhead: 120_000, in: session).tracks == ["t2"])
    }

    /// C11i: Show Clips in Finder takes the files of the set clips.
    @Test func showInFinderTakesTheSetFiles() {
        #expect(set.files(in: session) == ["fa", "fb"])
        #expect(Selection.none.files(in: session) == ["fa", "fb", "fc"], "no selection: every clip")
    }

    /// C11k (plan gate 1 item 1): a stale ID of the set never reaches Core.
    @Test func aPartlyStaleSetDeletesAndNudgesTheLiveClips() throws {
        let stale = GroupGesture.clips(["A", "B", "gone"])
        #expect(ids(try stale.deleted(session)) == ["C"])
        #expect(stale.nudge(by: 480, in: session)?.clips == ["A", "B"])
    }

    /// C13: I and O set a range at the playhead on the tracks of the set.
    @Test func theKeysLeaveTheClipKind() {
        #expect(set.settingIn(30_000, in: session) == Marks(inPoint: 30_000, tracks: ["t1", "t2"]))
        #expect(set.settingOut(30_000, in: session) == Marks(outPoint: 30_000, tracks: ["t1", "t2"]))
        #expect(
            Selection.none.settingIn(30_000, in: session)
                == Marks(inPoint: 30_000, tracks: ["t1", "t2", "t3"], tracksByDefault: true))
    }

    /// Clip-set-clipboard C6: Copy takes the live set clips whole, or the range. Control: the hull
    /// range 0 ..< 144,000 on t1 and t2 holds C.
    @Test func aClipSetExcerptHoldsOnlyTheSetClips() throws {
        let excerpt = try #require(try set.excerpt(in: session))
        #expect(excerpt == (try session.excerpt(of: ["A", "B"])) && excerpt.kind == .clips)
        #expect(excerpt.lanes.map { $0.clips.map(\.id) } == [["A"], ["B"]], "C is not copied")
        #expect(try GroupGesture.clips(["A", "B", "gone"]).excerpt(in: session) == excerpt, "a stale ID drops")
        #expect(try GroupGesture.clips(["gone"]).excerpt(in: session) == nil)
        #expect(try Selection.none.excerpt(in: session) == nil)
        let range = Selection.range(Marks(inPoint: 0, outPoint: 144_000, tracks: ["t1", "t2"]))
        #expect(try range.excerpt(in: session) == (try session.excerpt(of: 0..<144_000, on: ["t1", "t2"])))
        #expect(try range.excerpt(in: session)?.lanes[0].clips.map(\.id) == ["A", "C"], "the control holds C")
    }

    /// Clip-set-clipboard C8c: after a paste, a set excerpt selects the pasted clips, and a range
    /// excerpt selects the pasted range.
    @Test func theSelectionAfterAPasteFollowsTheExcerptKind() throws {
        let clips = try session.excerpt(of: ["A", "B"])
        #expect(
            Selection(pasted: ["A@500", "B@500"], of: clips, at: 500, on: ["t2", "t3"])
                == GroupGesture.clips(["A@500", "B@500"]))
        let range = try session.excerpt(of: 0..<48_000, on: ["t1"])
        #expect(
            Selection(pasted: ["A@500"], of: range, at: 500, on: ["t3"])
                == .range(Marks(inPoint: 500, outPoint: 48_500, tracks: ["t3"])))
    }

    /// C16: the input of Split Stereo to Mono is the selected clips on stereo tracks: a one-clip set,
    /// a set with a mono clip, and a range that holds a stereo clip whole. Control: a range that cuts
    /// the clip, and a mono set.
    @Test func stereoClipsAreTheSelectedClipsOnStereoTracks() throws {
        var session = session
        try session.addFile(AudioFile(id: "fs", path: "fs.wav", layout: .stereo, length: 480_000))
        try session.addTrack("t4", name: "T4", layout: .stereo)
        try session.place(Clip(id: "S", file: "fs", start: 0, offset: 0, length: 48_000), on: "t4")
        let whole = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1", "t4"])
        #expect(GroupGesture.clips(["S"]).stereoClips(in: session) == ["S"], "a click")
        #expect(GroupGesture.clips(["A", "S", "B"]).stereoClips(in: session) == ["S"], "the mono clips drop out")
        #expect(Selection.range(whole).stereoClips(in: session) == ["S"], "a range that holds S whole")
        let cut = Marks(inPoint: 100, outPoint: 48_000, tracks: ["t4"])
        #expect(Selection.range(cut).stereoClips(in: session) == [], "a range that cuts S")
        #expect(set.stereoClips(in: session) == [], "a mono set")
        #expect(GroupGesture.clips(["gone"]).stereoClips(in: session) == [], "a stale set")
    }

    /// C16: the range of Replace and Paste to Fill Selection is the range with a live track. A clip
    /// set, a range with no track, a range with one point, and a stale track give none, and a track
    /// that the session lost drops out of the tracks but not out of the range.
    @Test func theReplaceRangeIsTheRangeWithATrack() {
        let marks = Marks(inPoint: 1_000, outPoint: 9_000, tracks: ["t2"])
        #expect(Selection.range(marks).replaceRange(in: session) == 1_000..<9_000)
        #expect(
            Selection.range(Marks(inPoint: 1_000, outPoint: 9_000, tracks: ["t2", "gone"])).replaceRange(in: session)
                == 1_000..<9_000)
        #expect(Selection.range(Marks(inPoint: 1_000, outPoint: 9_000)).replaceRange(in: session) == nil, "no track")
        #expect(Selection.range(Marks(inPoint: 1_000, tracks: ["t1"])).replaceRange(in: session) == nil, "one point")
        #expect(
            Selection.range(Marks(inPoint: 1_000, outPoint: 9_000, tracks: ["gone"])).replaceRange(in: session) == nil)
        #expect(set.replaceRange(in: session) == nil, "a clip set is no range")
        #expect(Selection.none.replaceRange(in: session) == nil)
    }

    /// C16, C17: Duplicate copies the range on the lanes that Copy takes, or the live clips of the
    /// set, and the selection after it is the copy. One point, no track, a stale track, a stale set,
    /// and no selection give no source.
    @Test func duplicateTakesTheRangeOrTheSetAndSelectsTheCopy() throws {
        let marks = Marks(inPoint: 0, outPoint: 96_000, tracks: ["t1", "gone"])
        let range = try #require(Selection.range(marks).copySource(in: session))
        #expect(range == .range(0..<96_000, on: ["t1"]), "a track that the session lost drops out")
        var ranged = session
        let selected = try range.duplicate(&ranged)
        #expect(selected == .range(Marks(inPoint: 96_000, outPoint: 192_000, tracks: ["t1"])))
        #expect(
            try #require(ranged.track("t1")).clips.map(\.range) == [
                0..<48_000, 48_000..<96_000, 96_000..<144_000, 144_000..<192_000,
            ])

        let clips = try #require(set.copySource(in: session))
        #expect(clips == .clips(["A", "B"]))
        var copied = session
        let copy = try clips.duplicate(&copied)
        #expect(copy.selectedClips(in: copied).map(\.clip.range) == [144_000..<192_000, 240_000..<288_000])
        #expect(copied.clip("C")?.clip.range == 48_000..<96_000, "a clip outside the set stays")
        #expect(GroupGesture.clips(["A", "gone"]).copySource(in: session) == .clips(["A"]), "the live clips")

        let none: [(String, Selection)] = [
            ("no track", .range(Marks(inPoint: 0, outPoint: 96_000))),
            ("one point", .range(Marks(inPoint: 0, tracks: ["t1"]))),
            ("a stale track", .range(Marks(inPoint: 0, outPoint: 96_000, tracks: ["gone"]))),
            ("a stale set", GroupGesture.clips(["gone"])), ("no selection", .none),
        ]
        for (name, selection) in none { #expect(selection.copySource(in: session) == nil, "\(name)") }
    }

    /// Code gate L3 item 1: Duplicate copies the lanes and the clips that Copy takes. With t3
    /// following, I and O leave it out of both, and a range on its lane puts it in both; a stale
    /// track drops from both.
    @Test func duplicateCopiesTheLanesAndClipsThatCopyTakes() throws {
        var session = session
        try session.setFollowTrack(true, tracks: ["t3"])
        let io = Marks().settingIn(0, in: session).settingOut(144_000, in: session)
        let selections: [(String, Selection)] = [
            ("I and O, t3 follows", .range(io)),
            ("a range on the follow lane", .range(Marks.drag(from: 0, to: 144_000, lanes: (2, 2), in: session))),
            ("a stale track", .range(Marks(inPoint: 0, outPoint: 96_000, tracks: ["t1", "gone"]))),
            ("a clip set", set), ("a partly stale clip set", GroupGesture.clips(["A", "gone"])),
        ]
        for (name, selection) in selections {
            let copy = try #require(try selection.excerpt(in: session), "\(name): Copy takes it")
            switch try #require(selection.copySource(in: session), "\(name): Duplicate takes it") {
            case .range(let range, let tracks):
                #expect(tracks == copy.lanes.map(\.source), "\(name): the lanes")
                #expect(range.upperBound - range.lowerBound == copy.length, "\(name): the length")
            case .clips(let ids):
                #expect(Set(ids) == Set(copy.lanes.flatMap { $0.clips.map(\.id) }), "\(name): the clips")
            }
        }
        #expect(io.rippleScope(selectedOnly: false, in: session)?.selected == ["t1", "t2"], "t3 follows")
    }
}
