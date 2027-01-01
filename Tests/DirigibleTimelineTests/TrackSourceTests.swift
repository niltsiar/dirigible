import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The tracks that record after each action of the user, and the tracks that a ripple names. The fixture has t1,
/// t2, and t3 at 480 frames per point, with a gap on each lane from x 400 pt on. A word selection marks each
/// track that its Cut ripples, and only some of them have its words.
struct TrackSourceTests {
    let session: Session
    let all: Set<TrackID> = ["t1", "t2", "t3"]

    init() throws { session = try Fixture.session() }

    /// The range 48,000 to 96,000 of a selection of words on `words`.
    func wordMarks(_ tracks: Set<TrackID>, words: Set<TrackID>) -> Marks {
        Marks(inPoint: 48_000, outPoint: 96_000, tracks: tracks, records: .words(words))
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

    // MARK: Who records

    /// The tracks that record with only t3 armed, and the tracks that a ripple names, as the digits of their IDs: "12 3".
    /// "0" is none by default, and "-" is a refusal or no range.
    func outcome(_ selection: Selection?) throws -> String {
        func digits(_ tracks: [TrackID]) -> String {
            tracks.isEmpty ? "0" : tracks.map { String($0.rawValue.dropFirst()) }.joined()
        }
        let selection = try #require(selection)
        let inputs = try RecordScopeTests.withInputs(session, tracks: ["t1", "t2", "t3"])
        let records = (try? selection.recordScope(in: inputs, armed: ["t3"])).map { digits($0.tracks) } ?? "-"
        let scope = selection.marks?.rippleScope(selectedOnly: false, in: session)
        return records + " " + (scope.map { digits($0.named) } ?? "-")
    }

    func ruler(_ selection: Selection, _ from: Double, _ to: Double, y: Double = 10, shift: Bool = false) -> Selection?
    {
        drag(selection, from: .ruler(x: from, y: y), to: .ruler(x: to, y: y), shift: shift)
    }

    /// Each start has the frames 48,000 to 96,000. A track that the user named records, and with no named track the
    /// armed one.
    @Test func eachGestureRecordsOnlyTheTracksThatTheUserNamed() throws {
        typealias Gesture = (Selection) throws -> Selection?
        let starts: [(name: String, selection: Selection)] = [
            ("default", .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: all, tracksByDefault: true))),
            ("paste", .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t2"], records: .armed))),
            ("words of t1", .range(wordMarks(all, words: ["t1"]))),
            ("lane t1", .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"]))),
            ("a clip of t1", .clips(ClipSet("A"))),
        ]
        func header(_ track: TrackID, command: Bool = false, shift: Bool = false) -> Gesture {
            { $0.clickingHeader(track, command: command, shift: shift, in: session) }
        }
        func twice(_ track: TrackID) -> Gesture {
            let click = header(track, command: true)
            return { try click($0).flatMap(click) }
        }
        let gap = Place.lanes(x: 700, y: 70)
        let rows: [(name: String, gesture: Gesture, outcomes: [String])] = [
            ("a click on the header of t2", header("t2"), ["2 2", "2 2", "2 2", "2 2", "- -"]),
            ("Shift on the header of t2", header("t2", shift: true), ["2 123", "2 12", "12 12", "12 12", "- -"]),
            (
                "Shift on the lane of t2", { try click("t2", $0, shift: true) },
                ["2 0", "2 12", "12 12", "12 12", "12 12"]
            ),
            (
                "Shift-Command drag on the lane of t2",
                { drag($0, from: gap, to: .lanes(x: 750, y: 70), shift: true, command: true) },
                ["2 123", "2 12", "12 12", "12 12", "12 12"]
            ),
            ("Command on the header of t2", header("t2", command: true), ["3 13", "- 1", "1 1", "12 12", "- -"]),
            ("Command on the header of t3", header("t3", command: true), ["- 12", "3 123", "1 1", "13 13", "- -"]),
            ("Command two times on t1", twice("t1"), ["3 123", "3 12", "- -", "- -", "- -"]),
            ("Command two times on t2", twice("t2"), ["3 123", "3 12", "12 12", "1 1", "- -"]),
            ("Command two times on t3", twice("t3"), ["3 123", "- 12", "13 13", "1 1", "- -"]),
            ("a drag on the ruler", { ruler($0, 250, 350) }, ["3 0", "3 12", "3 123", "1 1", "3 0"]),
            (
                "a drag on the ruler over the range", { ruler($0, 120, 350) }, ["3 0", "3 12", "3 123", "1 1", "3 0"]
            ),
            (
                "a Shift-drag on the ruler", { ruler($0, 250, 350, shift: true) },
                ["3 0", "3 12", "1 123", "1 1", "1 123"]
            ),
            (
                "I, then O in the range",
                { .range(Selection.range($0.settingIn(60_000, in: session)).settingOut(84_000, in: session)) },
                ["3 0", "3 12", "1 123", "1 1", "1 1"]
            ),
            (
                "I, then O after the range",
                { .range(Selection.range($0.settingIn(120_000, in: session)).settingOut(168_000, in: session)) },
                ["3 0", "3 12", "3 123", "1 1", "1 1"]
            ),
            (
                "O, then I before the range",
                { .range(Selection.range($0.settingOut(40_000, in: session)).settingIn(20_000, in: session)) },
                ["3 0", "3 12", "3 123", "1 1", "1 1"]
            ),
            (
                "a short nudge", { $0.nudge(by: 480, in: session)?.selection },
                ["3 0", "3 12", "1 123", "1 1", "1 -"]
            ),
            (
                "a nudge past the range", { $0.nudge(by: 48_000, in: session)?.selection },
                ["3 0", "3 12", "1 123", "1 1", "1 -"]
            ),
        ]
        for row in rows {
            for (start, outcome) in zip(starts, row.outcomes) {
                #expect(try self.outcome(row.gesture(start.selection)) == outcome, "\(row.name) after \(start.name)")
            }
        }
        for (start, expected) in zip(starts.dropLast(), ["3 0", "3 12", "1 123", "1 1"]) {
            let edges = [
                ("the in point", ruler(start.selection, 100, 150, y: 20)),
                ("out", ruler(start.selection, 200, 250, y: 20)),
            ]
            for (edge, dragged) in edges {
                #expect(dragged != start.selection)
                #expect(try outcome(dragged) == expected, "a drag of \(edge) after \(start.name)")
            }
        }
    }

    /// The user added the track t4 and named it with a Shift-click on its lane. Then an Undo removed it.
    @Test func aNewRulerRangeNamesNoTrackThatIsGone() throws {
        let start = Marks(inPoint: 48_000, outPoint: 96_000, tracks: all, tracksByDefault: true)
        let old = Selection.range(start.extended(to: 96_000, lane: "t4", playhead: 48_000))
        #expect(try outcome(old) == "- 123", "the old range")
        #expect(try outcome(ruler(old, 250, 350, shift: true)) == "- 123", "a Shift-drag extends the old range")
        #expect(try outcome(ruler(old, 250, 350)) == "3 123", "a new range")

        let two = Selection.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t4"]))
        #expect(try outcome(ruler(two, 250, 350)) == "1 1", "the named track that is left")
    }

    /// The user touches only t1 and the time, in any order, so t2 never records.
    @Test func noOrderOfGesturesRecordsATrackThatTheUserDidNotTouch() throws {
        let gestures: [(Selection) throws -> Selection?] = [
            { $0.clickingHeader("t1", command: false, shift: true, in: session) },
            { $0.clickingHeader("t1", command: true, shift: false, in: session) },
            { try click("t1", $0, shift: true) },
            { drag($0, from: .lanes(x: 700, y: 10), to: .lanes(x: 750, y: 10), shift: true, command: true) },
            { ruler($0, 250, 350) }, { ruler($0, 400, 500, shift: true) },
            { .range($0.settingIn(120_000, in: session)) }, { .range($0.settingOut(168_000, in: session)) },
        ]
        let inputs = try RecordScopeTests.withInputs(session, tracks: ["t1", "t2", "t3"])
        var random = SeededGenerator(seed: 1)
        var takes = 0
        for _ in 0..<300 {
            let marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: all, tracksByDefault: true)
            let words = wordMarks(all, words: ["t1"])
            var selection = Selection.range(Bool.random(using: &random) ? marks : words)
            var order: [Int] = []
            for _ in 0..<5 {
                order.append(Int.random(in: gestures.indices, using: &random))
                selection = try #require(try gestures[order[order.count - 1]](selection))
                guard let scope = try? selection.recordScope(in: inputs, armed: ["t3"]) else { continue }
                takes += 1
                #expect(scope.tracks == ["t1"] || scope.tracks == ["t3"], "\(order) gives \(scope.tracks)")
            }
        }
        #expect(takes > 300)
    }

    /// The Shift-click names t1, and then the user takes out t2, and t1 two times.
    @Test func aTrackThatWasTakenOutStaysOutWhenANamedOneComesBack() throws {
        let start = Selection.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: all, tracksByDefault: true))
        let inputs = try RecordScopeTests.withInputs(session, tracks: ["t1", "t2", "t3"])
        var selection = try click("t1", start, shift: true)
        for (track, records) in [("t2", ["t1"]), ("t1", ["t3"]), ("t1", ["t1"])] as [(TrackID, [TrackID])] {
            selection = selection.clickingHeader(track, command: true, shift: false, in: session)
            #expect(try selection.recordScope(in: inputs, armed: ["t2", "t3"]).tracks == records, "\(track)")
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
            #expect(header.marks?.records == (row.left.isEmpty ? .armed : .named(Set(row.left))), "\(row)")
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
            #expect(result?.marks?.records == .named(Set(tracks)), "\(action)")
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
                    Marks(inPoint: 240_000, outPoint: 288_000, tracks: ["t1", "t2"], records: .armed)), "a paste")

        var doubled = session
        let source = try #require(words.copySource(in: session))
        let copy = try source.duplicate(&doubled)
        #expect(
            copy
                == .range(Marks(inPoint: 96_000, outPoint: 144_000, tracks: ["t1", "t2"], records: .armed)),
            "a duplicate")

        let clicked = pasted.clickingHeader("t2", command: true, shift: false, in: session)
        #expect(
            clicked.headerTracks(in: session) == ["t1"]
                && clicked.marks?.records == .armedSelected(from: ["t1", "t2"]),
            "then a click")
    }

    /// Track t2 follows in ripples and is highlighted, so a Cut of the words cuts it as a track that the
    /// edit names. With the default source it stays whole.
    @Test func aCutOfWordsRipplesAsToday() throws {
        var session = session
        try session.setFollowTrack(true, tracks: ["t2"])
        let copied = try session.excerpt(of: 48_000..<96_000, on: ["t2"])
        let rows: [(Marks.RecordTracks, byDefault: Bool, lane: [Range<Frames>], paste: [TrackID])] = [
            (.words(["t1"]), false, [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.named(all), false, [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.armed, false, [48_000..<60_000, 60_000..<72_000], ["t1"]),
            (.armed, true, [48_000..<96_000], ["t2"]),
        ]
        for (source, byDefault, lane, paste) in rows {
            let marks = Marks(
                inPoint: 60_000, outPoint: 84_000, tracks: all, tracksByDefault: byDefault, records: source)
            let scope = try #require(marks.rippleScope(selectedOnly: false, in: session))
            var cut = session
            try cut.rippleDelete(scope.range, on: scope.tracks, naming: scope.named)
            #expect(cut.track("t2")?.clips.map(\.range) == lane, "\(source)")
            #expect(marks.pasteTracks(for: copied, in: session) == paste, "\(source)")
        }
    }
}
