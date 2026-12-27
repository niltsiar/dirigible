import DirigibleCore
import Testing

/// Edit-commands criteria 1 to 4, with literal frames. Tracks "a" and "b" are mono, "s" is stereo.
/// File "f" is mono and "g" is stereo, 480 000 frames each. Clip "A" is on "a" at 0..<48 000,
/// clip "C" is on "b" at 90 000..<150 000, and clip "G" is on "s" at 0..<48 000.
struct ExcerptPasteTests: SessionSuite {
    var session: Session

    init() throws {
        session = try editFixture()
        try session.place(Clip(id: "A", file: "f", start: 0, offset: 0, length: 48_000), on: "a")
        try session.place(Clip(id: "C", file: "f", start: 90_000, offset: 0, length: 60_000), on: "b")
        try session.place(Clip(id: "G", file: "g", start: 0, offset: 0, length: 48_000), on: "s")
    }

    /// Control: an excerpt that keeps the timeline start gives start 12 000.
    @Test func anExcerptCutsTheEdgeClipsAndKeepsTheGap() throws {
        let excerpt = try session.excerpt(of: 12_000..<36_000, on: ["a"])
        #expect(excerpt.length == 24_000)
        #expect(excerpt.lanes.map(\.source) == ["a"])
        #expect(excerpt.lanes.first?.clips == [Clip(id: "A", file: "f", start: 0, offset: 12_000, length: 24_000)])

        let gap = try session.excerpt(of: 40_000..<100_000, on: ["a", "b"])
        #expect(gap.length == 60_000)
        #expect(gap.lanes.map(\.source) == ["a", "b"])
        #expect(
            gap.lanes.map(\.clips) == [
                [Clip(id: "A", file: "f", start: 0, offset: 40_000, length: 8_000)],
                [Clip(id: "C", file: "f", start: 50_000, offset: 0, length: 10_000)],
            ])
        #expect(throws: SessionError.unknownTrack("x")) { try session.excerpt(of: 0..<10, on: ["x"]) }
        #expect(throws: SessionError.frameOutOfRange) { try session.excerpt(of: -1..<10, on: ["a"]) }
        #expect(throws: SessionError.frameOutOfRange) {
            try session.excerpt(of: 0..<(Frames.limit + 1), on: ["a"])
        }
    }

    /// Control: a pasted clip that keeps its source ID gives "A" twice.
    @Test mutating func twoPastesAtOneFrameGetTwoFreeIDs() throws {
        let twice = try session.excerpt(of: 12_000..<36_000, on: ["a", "a"])
        #expect(try session.paste(twice, at: 96_000, on: ["a", "b"]) == ["A@96000", "A@96000-2"])
        #expect(lane("a").map(\.id) == ["A", "A@96000"])
        #expect(lane("b").map(\.id) == ["C", "A@96000-2", "C@120000"])
    }

    /// Control: a sum of `at` and the length before the range check traps with an overflow.
    @Test mutating func aPasteAtIntMaxRefusesAndDoesNotTrap() throws {
        let excerpt = try session.excerpt(of: 12_000..<36_000, on: ["a"])
        let before = session
        #expect(throws: SessionError.frameOutOfRange) { try session.paste(excerpt, at: Frames(.max), on: ["b"]) }
        #expect(session == before)
    }

    /// Render-link C8 (decision 0057): a paste in the same package keeps the record of a rendered
    /// file, so Restore Original of the pasted clip goes back to the source.
    @Test mutating func samePackageKeepsTheOrigin() throws {
        let origin = RenderOrigin(source: "f", offset: 1_000, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(AudioFile(id: "f NR", path: "f NR.wav", layout: .mono, length: 48_000, origin: origin))
        try session.place(Clip(id: "R", file: "f NR", start: 200_000, offset: 0, length: 48_000), on: "a")
        let excerpt = try session.excerpt(of: ["R"])

        let pasted = try session.paste(excerpt, at: 300_000, on: ["b"])

        #expect(pasted == ["R@300000"] && session.clip("R@300000")?.clip.file == "f NR")
        #expect(session.files["f NR"]?.origin == origin)
        try session.restoreOriginals(pasted)
        #expect(
            session.clip("R@300000")?.clip
                == Clip(id: "R@300000", file: "f", start: 300_000, offset: 1_000, length: 48_000))
    }
}

/// Tracks "a" and "b" (mono) and "s" (stereo); files "f" (mono) and "g" (stereo), 480 000 frames each.
func editFixture() throws -> Session {
    var session = Session(sampleRate: 48_000)
    try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
    try session.addFile(AudioFile(id: "g", path: "g.wav", layout: .stereo, length: 480_000))
    try session.addTrack("a", name: "A", layout: .mono)
    try session.addTrack("b", name: "B", layout: .mono)
    try session.addTrack("s", name: "S", layout: .stereo)
    return session
}

/// Clip-set-clipboard C1 to C5 (decision 0038). Tracks t1, t2 (mono, or the stereo "s"), and t3.
/// The set clips: A on t1 at 48 000..<96 000 and C on t3 at 144 000..<192 000. B on t1 at
/// 96 000..<144 000 is not in the set.
extension ExcerptPasteTests {
    static func setFixture(middle: TrackID = "t2") throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.addTrack(middle, name: "M", layout: middle == "s" ? .stereo : .mono)
        try session.addTrack("t3", name: "T3", layout: .mono)
        for (id, start, track) in [("A", 48_000, "t1"), ("B", 96_000, "t1"), ("C", 144_000, "t3")] {
            try session.place(
                Clip(id: ClipID(id), file: "f", start: Frames(start), offset: Frames(start), length: 48_000),
                on: TrackID(track))
        }
        return session
    }

    /// C1. Control: the hull range excerpt holds B.
    @Test func aClipSetExcerptKeepsOffsetsAndEmptyLanes() throws {
        let session = try Self.setFixture()
        let excerpt = try session.excerpt(of: ["A", "C"])
        #expect(excerpt.kind == .clips && excerpt.length == 144_000)
        #expect(excerpt.lanes.map(\.source) == ["t1", "t2", "t3"])
        #expect(
            excerpt.lanes.map(\.clips) == [
                [Clip(id: "A", file: "f", start: 0, offset: 48_000, length: 48_000)], [],
                [Clip(id: "C", file: "f", start: 96_000, offset: 144_000, length: 48_000)],
            ])
        #expect(try session.excerpt(of: ["C", "A"]) == excerpt, "the ID order does not change the excerpt")
        let hull = try session.excerpt(of: 48_000..<192_000, on: ["t1", "t2", "t3"])
        #expect(hull.kind == .range && hull.lanes[0].clips.map(\.id) == ["A", "B"], "the control holds B")
    }

    /// C4 (decision 0036): P and Q join with a 20 ms crossfade, and Q joins R (not in the set) with
    /// one. Control: a paste with no join repair keeps the crossfade of Q@448000 to no clip.
    @Test func aClipSetPasteKeepsAJoinedCrossfadeAndDropsAnOrphan() throws {
        var session = try Self.setFixture()
        for (id, start, offset) in [("P", 200_000, 10_000), ("Q", 248_000, 100_000), ("R", 296_000, 300_000)] {
            try session.place(
                Clip(id: ClipID(id), file: "f", start: Frames(start), offset: Frames(offset), length: 48_000), on: "t2")
        }
        try session.setCrossfades(["P": 960, "Q": 960])
        let excerpt = try session.excerpt(of: ["P", "Q"])

        try session.paste(excerpt, at: 400_000, on: ["t2"])

        #expect(session.clip("P@400000")?.clip.crossfades == Crossfades(start: 0, end: 960))
        #expect(session.clip("Q@448000")?.clip.crossfades == Crossfades(start: 960, end: 0), "the orphan goes")
        #expect(session.clip("Q")?.clip.crossfades == Crossfades(start: 960, end: 960), "the source keeps it")
    }
}
