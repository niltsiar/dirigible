import Testing

@testable import DirigibleCore

/// Multi-clip-selection criteria C7 to C9: a nudge with a lane offset. Tracks t1, t2, t3 (mono)
/// and st (stereo); files f and h (mono). "A" (file f) and "B" (file h) join on t1 at 1 000 and
/// 5 000; "W" is on t2 at 0..<10 000.
struct NudgeLanesTests: SessionSuite {
    var session: Session

    init() throws {
        session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        try session.addFile(AudioFile(id: "h", path: "h.wav", layout: .mono, length: 480_000))
        for (id, layout) in [("t1", ChannelLayout.mono), ("t2", .mono), ("t3", .mono), ("st", .stereo)] {
            try session.addTrack(TrackID(id), name: id, layout: layout)
        }
        try session.place(Clip(id: "A", file: "f", start: 1_000, offset: 1_000, length: 4_000), on: "t1")
        try session.place(Clip(id: "B", file: "h", start: 5_000, offset: 1_000, length: 4_000), on: "t1")
        try session.place(Clip(id: "W", file: "h", start: 0, offset: 0, length: 10_000), on: "t2")
    }

    /// C7: "A" goes to t2, where "W" also moves away to t3. Control: a loop that takes out and puts
    /// in one lane at a time cuts "W" with "A" before "W" moves.
    @Test mutating func aLaneOffsetMovesClipsOutBeforeTheyGoIn() throws {
        try session.nudge(["A", "W"], by: 2_000, lanes: 1)
        #expect(lane("t1") == [Clip(id: "B", file: "h", start: 5_000, offset: 1_000, length: 4_000)])
        #expect(lane("t2") == [Clip(id: "A", file: "f", start: 3_000, offset: 1_000, length: 4_000)])
        #expect(lane("t3") == [Clip(id: "W", file: "h", start: 2_000, offset: 0, length: 10_000)])
    }

    @Test mutating func zeroOffsetAndZeroLanesChangesNothing() throws {
        try session.setCrossfades(["A": 960])
        let before = session
        try session.nudge(["A"], by: 0, lanes: 0)
        #expect(session == before)
        #expect(throws: SessionError.unknownClip("x")) { try session.nudge(["x"], by: 0, lanes: 1) }
        #expect(session == before)
    }
}
