import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Who chose the tracks of the marks, after each action of the user. The fixture has t1, t2, and t3 at 480
/// frames per point, with a gap on each lane from x 400 pt on. A word selection marks each track that its
/// Cut ripples, and only some of them have its words.
struct TrackSourceTests {
    let session: Session
    let all: Set<TrackID> = ["t1", "t2", "t3"]

    init() throws { session = try Fixture.session() }

    /// The range 48,000 to 96,000 of a selection of words on `words`.
    func wordMarks(_ tracks: Set<TrackID>, words: Set<TrackID>) -> Marks {
        Marks(inPoint: 48_000, outPoint: 96_000, tracks: tracks, trackSource: .words(words))
    }

    /// The selection after a press at `from` and a mouse-up at `to`.
    func drag(
        _ selection: Selection, from: Place, to: Place, shift: Bool = false, command: Bool = false
    ) -> Selection? {
        let context = GestureContext(
            session: session, selection: selection, playhead: 24_000, geometry: Fixture.geometry, canEdit: true,
            canRipple: true, snaps: false, showsGrid: false)
        var gesture = TimelineGesture()
        _ = gesture.handle(.down(from, shift: shift, command: command), context)
        for case .selection(let selection) in gesture.handle(.up(to), context) { return selection }
        return nil
    }

    /// A click in the gap of the lane `track`.
    func click(_ track: TrackID, _ selection: Selection, shift: Bool = false, command: Bool = false) throws
        -> Selection
    {
        let lane = try #require(session.tracks.firstIndex { $0.id == track })
        let place = Place.lanes(x: 700, y: Double(lane) * 60 + 10)
        return try #require(drag(selection, from: place, to: place, shift: shift, command: command))
    }

    @Test func aRulerDragKeepsTheTracksOfTheWords() {
        for source in [Marks.TrackSource.words(["t1"]), .chosen, .pasted] {
            let marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t2"], trackSource: source)
            func ruler(_ from: Double, _ to: Double, y: Double = 10, shift: Bool = false) -> Marks? {
                drag(.range(marks), from: .ruler(x: from, y: y), to: .ruler(x: to, y: y), shift: shift)?.marks
            }
            let results: [(String, Marks?)] = [
                ("a ruler drag", ruler(250, 350)), ("a Shift-drag on the ruler", ruler(250, 350, shift: true)),
                ("a drag of the in point", ruler(100, 150, y: 20)),
                ("a drag of the out point", ruler(200, 250, y: 20)),
                ("I", marks.settingIn(60_000, in: session)), ("O", marks.settingOut(60_000, in: session)),
                ("a nudge", marks.nudge(by: 480, in: session)?.marks),
            ]
            for (action, result) in results {
                #expect(result?.trackSource == source, "\(action) after \(source)")
                #expect(result?.tracks == ["t1", "t2"], "\(action) after \(source)")
                #expect(result?.inPoint != marks.inPoint || result?.outPoint != marks.outPoint, "\(action) did nothing")
            }
        }
    }

    /// The user clicks the highlighted track of the other person to take that person out.
    @Test func aCommandClickAfterWordsStartsFromTheirTracks() throws {
        let rows: [(tracks: Set<TrackID>, words: Set<TrackID>, clicks: [TrackID], left: [TrackID])] = [
            (["t1", "t2"], ["t1"], ["t2"], ["t1"]),
            (["t1", "t2"], ["t1"], ["t2", "t2"], ["t1", "t2"]),
            (all, ["t1"], ["t3"], ["t1"]),
            (all, ["t1"], ["t3", "t3"], ["t1", "t3"]),
            (all, ["t1", "t2"], ["t2"], ["t1"]),
            (all, ["t1"], ["t1"], []),
            (["t1", "t2"], ["t1"], ["t3"], ["t1", "t3"]),
        ]
        for row in rows {
            let words = Selection.range(wordMarks(row.tracks, words: row.words))
            var (header, lane) = (words, words)
            for track in row.clicks {
                header = header.clickingHeader(track, command: true, shift: false, in: session)
                lane = try click(track, lane, command: true)
            }
            #expect(header.headerTracks(in: session) == row.left, "\(row)")
            #expect(header.marks?.trackSource == .chosen, "\(row)")
            #expect(lane == header, "\(row): a lane has the rule of a header")
        }
    }

    @Test func aShiftClickAddsItsLaneToTheTracksOfTheWords() throws {
        let words = Selection.range(wordMarks(all, words: ["t1"]))
        let gap = Place.lanes(x: 700, y: 70)
        let results: [(String, Selection?, [TrackID])] = [
            ("a click on t2", try click("t2", words, shift: true), ["t1", "t2"]),
            ("a click on t1", try click("t1", words, shift: true), ["t1"]),
            (
                "a drag on t2", drag(words, from: gap, to: .lanes(x: 750, y: 70), shift: true, command: true),
                ["t1", "t2"]
            ),
            (
                "a click on the header of t2",
                words.clickingHeader("t2", command: false, shift: true, in: session), ["t1", "t2"]
            ),
        ]
        for (action, result, tracks) in results {
            #expect(result?.headerTracks(in: session) == tracks, "\(action)")
            #expect(result?.marks?.trackSource == .chosen, "\(action)")
        }
    }

    /// A copy of a word range is on all tracks, so the tracks of its paste are no choice.
    @Test func aPasteIsNoChoiceOfTheUser() throws {
        let words = Selection.range(wordMarks(["t1", "t2"], words: ["t1"]))
        let excerpt = try #require(try words.excerpt(in: session))
        let pasted = Selection(pasted: [], of: excerpt, at: 240_000, on: ["t1", "t2"])
        #expect(
            pasted
                == .range(
                    Marks(inPoint: 240_000, outPoint: 288_000, tracks: ["t1", "t2"], trackSource: .pasted)), "a paste")

        var doubled = session
        let source = try #require(words.copySource(in: session))
        let copy = try source.duplicate(&doubled)
        #expect(
            copy
                == .range(Marks(inPoint: 96_000, outPoint: 144_000, tracks: ["t1", "t2"], trackSource: .pasted)),
            "a duplicate")

        let clicked = pasted.clickingHeader("t2", command: true, shift: false, in: session)
        #expect(clicked.headerTracks(in: session) == ["t1"] && clicked.marks?.trackSource == .chosen, "then a click")
    }

    /// Track t2 follows in ripples and is highlighted, so a Cut of the words cuts it as a track that the
    /// edit names. With the default source it stays whole.
    @Test func aCutOfWordsRipplesAsToday() throws {
        var session = session
        try session.setFollowTrack(true, tracks: ["t2"])
        let copied = try session.excerpt(of: 48_000..<96_000, on: ["t2"])
        let rows: [(Marks.TrackSource, lane: [Range<Frames>], paste: [TrackID])] = [
            (.words(["t1"]), [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.chosen, [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.pasted, [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.byDefault, [48_000..<96_000], ["t2"]),
        ]
        for (source, lane, paste) in rows {
            let marks = Marks(inPoint: 60_000, outPoint: 84_000, tracks: all, trackSource: source)
            let scope = try #require(marks.rippleScope(selectedOnly: false, in: session))
            var cut = session
            try cut.rippleDelete(scope.range, on: scope.tracks, naming: scope.named)
            #expect(cut.track("t2")?.clips.map(\.range) == lane, "\(source)")
            #expect(marks.pasteTracks(for: copied, in: session) == paste, "\(source)")
        }
    }

    /// An Undo can remove a track of the words, also the last one. The other tracks of the marks stay, and
    /// the source does not name them.
    @Test func aTrackThatIsGoneLeavesTheSource() {
        let one = wordMarks(["t1", "t2", "gone"], words: ["t1", "gone"]).live(in: session)
        #expect(one == wordMarks(["t1", "t2"], words: ["t1"]))
        let none = wordMarks(["t2", "gone"], words: ["gone"]).live(in: session)
        #expect(none == wordMarks(["t2"], words: []))
    }
}
