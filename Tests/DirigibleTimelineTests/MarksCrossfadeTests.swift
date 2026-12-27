import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Command-F at a butt join (decision 0036, criteria C1 to C9 of run 11c-2). Clip A (1 s by
/// default, file fa, offset 0) ends at the join J = 96,000, and clip B (1 s, file fb) starts at J
/// with 48,000 frames of handle by default. A has 96,000 - its length frames of handle after it.
/// Clip C is on t2. 48 kHz.
struct MarksCrossfadeTests {
    static func session(
        a length: Frames = 48_000, bOffset: Frames = 48_000, bFile: FileID = "fb", aFades: Fades = .zero
    ) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "fa", path: "fa.wav", layout: .mono, length: 96_000))
        try session.addFile(AudioFile(id: "fb", path: "fb.wav", layout: .mono, length: 144_000))
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.addTrack("t2", name: "T2", layout: .mono)
        try session.place(
            Clip(id: "A", file: "fa", start: 96_000 - length, offset: 0, length: length, fades: aFades), on: "t1")
        try session.place(Clip(id: "B", file: bFile, start: 96_000, offset: bOffset, length: 48_000), on: "t1")
        try session.place(Clip(id: "C", file: "fa", start: 0, offset: 0, length: 96_000), on: "t2")
        return session
    }

    func marks(_ range: Range<Frames>, tracks: Set<TrackID> = ["t1"]) -> Marks {
        Marks(inPoint: range.lowerBound, outPoint: range.upperBound, tracks: tracks)
    }

    func crossfades(_ id: ClipID, _ session: Session?) -> Crossfades? { session?.clip(id)?.clip.crossfades }
    func fades(_ id: ClipID, _ session: Session?) -> Fades? { session?.clip(id)?.clip.fades }

    /// C1: a range across J gives 2 x min(J - in, out - J), centered on J. Fail value: 3,000.
    @Test func aRangeAcrossAJoinGivesTwiceTheNearerSide() throws {
        let session = try Self.session()
        let marks = marks(95_000..<97_500)

        #expect(byClipID(marks.crossfadeJoins(in: session), session) { ($0.index, $0.length) } == ["A": 2_000])
        let result = try marks.faded(session)
        #expect(crossfades("A", result) == Crossfades(start: 0, end: 2_000))
        #expect(crossfades("B", result) == Crossfades(start: 2_000, end: 0))
        #expect(fades("A", result) == .zero && fades("B", result) == .zero, "no free edge in the range")
    }

    /// C6: the length clamps to 2 x the shorter handle. Fail value: 602. B with no handle gets no
    /// crossfade.
    @Test func theLengthClampsToTheHandle() throws {
        let short = try marks(95_000..<97_500).faded(try Self.session(bOffset: 300))
        #expect(crossfades("A", short) == Crossfades(start: 0, end: 600))
        #expect(try marks(95_000..<97_500).faded(try Self.session(bOffset: 0)) == nil, "no handle before B")
    }

    /// C35: at a seamless join (B plays on in A's file) with two gains, Command-F makes the
    /// crossfade of a butt join. With equal gains and no fade at the join it skips the join, also a
    /// crossfade there that a gain edit kept, so with no other change the window beeps. Fail value of the old limit 0: nil.
    @Test func commandFCrossfadesASeamlessJoinWithTwoGains() throws {
        var session = try Self.session(bOffset: 48_000, bFile: "fa")
        #expect(session.clip("B")?.clip.isSeamless(with: session.clip("A")!.clip) == false)
        #expect(session.clip("A")?.clip.isSeamless(with: session.clip("B")!.clip) == true)
        #expect(try marks(95_000..<97_500).faded(session) == nil, "equal gains")

        try session.setGain(Gain(dB: -6)!, clip: "B")
        let result = try marks(95_000..<97_500).faded(session)
        #expect(crossfades("A", result) == Crossfades(start: 0, end: 2_000))
        #expect(crossfades("B", result) == Crossfades(start: 2_000, end: 0))
        #expect(crossfades("A", try marks(0..<200_000).faded(session)) == Crossfades(start: 0, end: 960), "whole clips")

        try session.setCrossfades(["A": 960])
        #expect(try marks(95_520..<96_480).faded(session) == nil, "960 again")
        #expect(crossfades("A", try marks(95_000..<97_500).faded(session)) == Crossfades(start: 0, end: 2_000))
        try session.setGain(.zero, clip: "B")
        #expect(try marks(95_000..<97_500).faded(session) == nil, "equal gains keep the crossfade")
        #expect(crossfades("A", session) == Crossfades(start: 0, end: 960))
    }

    /// C35: at a seamless join with equal gains, a fade-out on A and a fade-in on B make a dip, so
    /// Command-F crossfades the join and replaces the two fades.
    @Test func commandFCrossfadesASeamlessJoinWithFadesAtEqualGains() throws {
        var session = try Self.session(bOffset: 48_000, bFile: "fa", aFades: Fades(fadeIn: 0, fadeOut: 4_800)!)
        try session.setFades(["B": Fades(fadeIn: 4_800, fadeOut: 0)!])
        let result = try marks(95_000..<97_500).faded(session)
        #expect(crossfades("A", result) == Crossfades(start: 0, end: 2_000))
        #expect(fades("A", result) == .zero && fades("B", result) == .zero)
    }

    /// C8: the crossfade replaces a fade-out of A at J.
    @Test func theCrossfadeReplacesAFadeAtTheJoin() throws {
        let session = try Self.session(aFades: Fades(fadeIn: 0, fadeOut: 4_800)!)
        let result = try marks(95_000..<97_500).faded(session)
        #expect(crossfades("A", result) == Crossfades(start: 0, end: 2_000))
        #expect(fades("A", result) == .zero)
    }

    /// A short middle clip between two joins: the first join takes the room of the clip, and the
    /// second join gets what is left (here 0), so the two halves never pass the length of B.
    @Test func twoJoinsShareTheRoomOfAShortClip() throws {
        var session = try Self.session()
        try session.trim("B", to: 96_000..<96_600)
        try session.place(Clip(id: "D", file: "fa", start: 96_600, offset: 50_000, length: 40_000), on: "t1")

        let marks = marks(50_000..<130_000)
        #expect(byClipID(marks.crossfadeJoins(in: session), session) { ($0.index, $0.length) } == ["A": 1_200])
        let result = try marks.faded(session)
        #expect(crossfades("B", result) == Crossfades(start: 1_200, end: 0))
    }
}

/// The lane edits of Command-F by clip ID. `read` gives the index in the lane and the value of one edit.
func byClipID<Edit, Value>(
    _ edits: [Int: [Edit]]?, _ session: Session, _ read: (Edit) -> (index: Int, value: Value)
) -> [ClipID: Value]? {
    edits.map { edits in
        Dictionary(
            uniqueKeysWithValues: edits.flatMap { track, list in
                list.map(read).map { (session.tracks[track].clips[$0.index].id, $0.value) }
            })
    }
}
