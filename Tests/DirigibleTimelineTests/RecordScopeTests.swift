import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The range and the tracks that a take over a selection records. The fixture has clip A (48,000 to 96,000)
/// and clip B (144,000 to 192,000) on t1, clip C (48,000 to 96,000) on t2, and no clip on t3. The tracks t1
/// and t2 have an input, and t3 has none.
struct RecordScopeTests {
    let session: Session

    init() throws { session = try Self.withInputs(Fixture.session()) }

    static func withInputs(_ session: Session, tracks: [TrackID] = ["t1", "t2"]) throws -> Session {
        var session = session
        for id in tracks {
            let stereo = session.track(id)?.layout == .stereo
            try session.setRoute(.device(uid: "mic", channels: stereo ? .stereo(1, 2) : .mono(1)), track: id)
        }
        return session
    }

    /// The range 48,000 to 96,000.
    func range(_ tracks: Set<TrackID>, _ records: Marks.RecordTracks) -> Selection {
        .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: tracks, records: records))
    }

    /// The other person is armed and highlighted, and does not record.
    @Test func aWordSelectionNamesOnlyTheTracksOfItsWords() throws {
        let words = range(["t1", "t2"], .words(["t1"]))
        #expect(
            try words.recordScope(in: session, armed: ["t1", "t2"])
                == RecordScope(range: 48_000..<96_000, tracks: ["t1"]))
        #expect(
            try range(["t1", "t2"], .words(["t1", "t2"])).recordScope(in: session, armed: []).tracks == ["t1", "t2"],
            "words of both")
        for records in [Marks.RecordTracks.words(["gone"]), .named(["gone"])] {
            #expect(throws: RecordScopeRefusal.noSelection, "an Undo removed the track: \(records)") {
                try range(["t1", "t2"], records).recordScope(in: session, armed: ["t1"])
            }
        }
    }

    /// The words of t1 and t3, and t3 has no input. A take would leave out one of the two persons.
    @Test func wordsOfAPersonWithNoInputRefuse() throws {
        func tracks(_ records: Marks.RecordTracks) throws -> [TrackID] {
            try range(["t1", "t2", "t3"], records).recordScope(in: session, armed: ["t1"]).tracks
        }
        #expect(throws: RecordScopeRefusal.noInput(["t3"])) { try tracks(.words(["t1", "t3"])) }
        #expect(throws: RecordScopeRefusal.noInput(["t3"])) { try tracks(.words(["t3"])) }
        #expect(throws: RecordScopeRefusal.noInput(["t1", "t3"]), "both persons") {
            try range(["t1", "t3"], .words(["t3", "t1"])).recordScope(in: Fixture.session(), armed: [])
        }
        #expect(try tracks(.words(["t1", "t2"])) == ["t1", "t2"])
        #expect(try tracks(.words(["t1", "gone"])) == ["t1"], "an Undo removed the other track")
        #expect(try tracks(.named(["t1", "t3"])) == ["t1"], "lanes, for example with a music track")
    }

    // MARK: The end of a word selection

    /// t1 and t2 with an input, a clip from 0 on, and the words `t1` and `t2`.
    static func spoken(t1: [TranscriptTextTests.Spoken], t2: [TranscriptTextTests.Spoken]) throws -> Session {
        try withInputs(TranscriptTextTests.session([.init("t1", "Host", t1), .init("t2", "Guest", t2)]))
    }

    static let last: TranscriptTextTests.Spoken = (48_000, 96_000, "last")
    static let far: TranscriptTextTests.Spoken = (900_000, 910_000, "far")

    func end(_ session: Session, words: Set<TrackID> = ["t1"]) throws -> Frames {
        try range(["t1", "t2"], .words(words)).recordScope(in: session, armed: []).range.upperBound
    }

    @Test func aWordSelectionEndsInThePause() throws {
        let long = try Self.spoken(t1: [Self.last, (240_000, 250_000, "next")], t2: [Self.far])
        #expect(try end(long) == 144_000, "1 s of a pause of 3 s")
        #expect(
            try end(Self.spoken(t1: [Self.last, (115_200, 120_000, "next")], t2: [Self.far])) == 112_800,
            "0.35 s of a pause of 0.4 s")
        #expect(
            try end(Self.spoken(t1: [Self.last, (96_960, 120_000, "next")], t2: [Self.far])) == 96_000,
            "nothing of a pause of 20 ms")

        var cut = long
        try cut.clear(100_000..<120_000, on: ["t1"])
        #expect(try end(cut) == 117_600, "50 ms before the next clip")
        try cut.clear(100_000..<1_000_000_000, on: ["t1"])
        #expect(try end(cut) == 144_000, "the end of the clip of the words is no stop")

        let other = try Self.spoken(t1: [Self.last], t2: [(48_000, 60_000, "yes"), (115_200, 120_000, "but")])
        #expect(try end(other) == 144_000, "a word of a track that does not record is no stop")
        #expect(try end(other, words: ["t1", "t2"]) == 112_800, "a word of the other track that records")

        let words = range(["t1", "t2"], .words(["t1"]))
        let out = Selection.range(words.settingOut(130_000, in: long))
        #expect(try out.recordScope(in: long, armed: []).range == 48_000..<130_000, "O keeps its end")
        let moved = Selection.range(words.settingIn(60_000, in: long))
        #expect(try moved.recordScope(in: long, armed: []).range == 60_000..<144_000, "I keeps the pause")
        #expect(
            try range(["t1"], .named(["t1"])).recordScope(in: long, armed: []).range == 48_000..<96_000, "a drawn range"
        )
    }

    /// With words and a clip start at random places, the added pause is at most 1 s, and it has no word, no clip
    /// start, and no frame of the 50 ms before one.
    @Test func thePauseNeverReachesTheNextSound() throws {
        var random = SeededGenerator(seed: 1)
        for _ in 0..<50 {
            let next = Int.random(in: 96_000..<160_000, using: &random)
            let other = Int.random(in: 96_000..<160_000, using: &random)
            let gap = Int.random(in: 96_001..<160_000, using: &random)
            var session = try Self.spoken(
                t1: [Self.last, (next, next + 24_000, "next")],
                t2: [(48_000, 60_000, "yes"), (other, other + 24_000, "but")])
            try session.clear(96_000..<Frames(gap), on: ["t1"])
            let result = try end(session, words: ["t1", "t2"])
            let shown = session.words(on: ["t1", "t2"]).map(\.range.lowerBound).filter { $0 >= 96_000 }
            let nearest = try #require((shown + [Frames(gap)]).min())
            #expect(result >= 96_000 && result <= 144_000, "\(next) \(other) \(gap)")
            #expect(result == 96_000 || result + 2_400 <= nearest, "\(next) \(other) \(gap)")
            #expect(result == 144_000 || nearest <= result + 2_400, "too short: \(next) \(other) \(gap)")
        }
    }

    // MARK: Clips

    @Test func aClipOutsideTheSelectionRefuses() throws {
        var session = session
        func clips(_ ids: Set<ClipID>) throws -> Selection { .clips(try #require(ClipSet(ids))) }
        #expect(throws: RecordScopeRefusal.otherClip("t1"), "A is between C and B, on the track of B") {
            try clips(["B", "C"]).recordScope(in: session, armed: [])
        }
        #expect(
            try clips(["A", "B", "C"]).recordScope(in: session, armed: [])
                == RecordScope(range: 48_000..<192_000, tracks: ["t1", "t2"]), "the repair")
        #expect(
            try clips(["A"]).recordScope(in: session, armed: [])
                == RecordScope(range: 48_000..<96_000, tracks: ["t1"]), "a clip of another track is no reason")

        try session.place(Clip(id: "before", file: "fa", start: 24_000, offset: 0, length: 24_000), on: "t1")
        try session.place(Clip(id: "after", file: "fa", start: 96_000, offset: 0, length: 24_000), on: "t1")
        #expect(
            try clips(["A"]).recordScope(in: session, armed: [])
                == RecordScope(range: 48_000..<96_000, tracks: ["t1"]), "two clips that only touch the span")
    }

    /// The clips of t2 are before and after clip A, and t2 has no input.
    @Test func aClipOnATrackThatDoesNotRecordGivesNoEnd() throws {
        var session = try Self.withInputs(Fixture.session(), tracks: ["t1"])
        try session.place(Clip(id: "intro", file: "fa", start: 0, offset: 0, length: 24_000), on: "t2")
        try session.place(Clip(id: "music", file: "fa", start: 240_000, offset: 0, length: 144_000), on: "t2")
        func scope(_ ids: Set<ClipID>) throws -> RecordScope {
            let clips = try #require(ClipSet(ids))
            return try Selection.clips(clips).recordScope(in: session, armed: [])
        }
        for other in ["intro", "music"] as [ClipID] {
            #expect(try scope(["A", other]) == RecordScope(range: 48_000..<96_000, tracks: ["t1"]), "\(other)")
        }
        session = try Self.withInputs(session)
        #expect(
            try scope(["A", "C", "intro"]) == RecordScope(range: 0..<96_000, tracks: ["t1", "t2"]), "both record")
    }

    // MARK: The tracks

    /// A ruler drag, I and O, and a paste choose no track.
    @Test func aRangeByDefaultNamesTheArmedTracks() throws {
        let one = try Self.withInputs(Fixture.session(), tracks: ["t1"])
        for source in ["default", "paste"] {
            let all = Selection.range(
                Marks(
                    inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t2", "t3"], tracksByDefault: source == "default",
                    records: .armed))
            func tracks(_ session: Session, armed: Set<TrackID>) throws -> [TrackID] {
                try all.recordScope(in: session, armed: armed).tracks
            }
            #expect(try tracks(session, armed: ["t1", "t2"]) == ["t1", "t2"], "\(source)")
            #expect(try tracks(session, armed: ["t2"]) == ["t2"], "\(source)")
            #expect(throws: RecordScopeRefusal.noArmedTrack, "\(source)") { try tracks(session, armed: []) }
            #expect(try tracks(one, armed: []) == ["t1"], "\(source): the only input, not armed")
            #expect(try tracks(one, armed: ["t2"]) == ["t1"], "\(source): an armed track with no input")
            #expect(throws: RecordScopeRefusal.noInput(["t1", "t2", "t3"]), "\(source)") {
                try tracks(Fixture.session(), armed: ["t1"])
            }
        }
    }

    /// The user named the track of the clip, and the tracks that the drag adds do not record, armed or not.
    @Test func aShiftDragOnTheRulerFromAClipAddsNoTrack() throws {
        let session = try Self.withInputs(Fixture.session(), tracks: ["t1", "t2", "t3"])
        let context = GestureContext(
            session: session, selection: .clips(ClipSet("A")), playhead: 24_000, geometry: Fixture.geometry,
            canEdit: true, canRipple: true, snaps: false, showsGrid: false)
        var gesture = TimelineGesture()
        _ = gesture.handle(.down(.ruler(x: 250, y: 10), shift: true, command: false), context)
        let selections = gesture.handle(.up(.ruler(x: 350, y: 10)), context).compactMap { effect in
            if case .selection(let selection) = effect { selection } else { nil }
        }
        let dragged = try #require(selections.last)
        #expect(
            try dragged.recordScope(in: session, armed: ["t2"])
                == RecordScope(range: 48_000..<168_000, tracks: ["t1"]))
    }

    @Test func aChosenTrackRecordsWithItsInput() throws {
        func tracks(_ chosen: Set<TrackID>) throws -> [TrackID] {
            try range(chosen, .named(chosen)).recordScope(in: session, armed: []).tracks
        }
        #expect(try tracks(["t2", "t1"]) == ["t1", "t2"], "in session order, not armed")
        #expect(try tracks(["t1", "t3"]) == ["t1"], "the track with no input does not record")
        #expect(try tracks(["t1", "gone"]) == ["t1"], "an Undo removed a track")
        #expect(throws: RecordScopeRefusal.noInput(["t3"])) { try tracks(["t3"]) }
    }

    @Test func aSelectionWithNoFramesRefuses() {
        let empty: [(String, Marks)] = [
            ("nothing", Marks()), ("only In", Marks(inPoint: 48_000, tracks: ["t1"])),
            ("only Out", Marks(outPoint: 48_000, tracks: ["t1"])),
            ("In equal to Out", Marks(inPoint: 48_000, outPoint: 48_000, tracks: ["t1"])),
        ]
        for (name, marks) in empty {
            #expect(throws: RecordScopeRefusal.noSelection, "\(name)") {
                try Selection.range(marks).recordScope(in: session, armed: ["t1"])
            }
        }
        #expect(throws: RecordScopeRefusal.noSelection, "a clip that is gone") {
            try Selection.clips(ClipSet("gone")).recordScope(in: session, armed: ["t1"])
        }
    }
}
