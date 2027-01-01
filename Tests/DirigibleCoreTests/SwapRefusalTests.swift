import Testing

@testable import DirigibleCore

/// What a swap to a reading of another length must not move (decision 0090, C19): after a swap and a swap back, each
/// marker, each follow clip, and each passage of another track is at its place. The session is that of
/// `UnplacedFramesTests`: the passage at 100 to 110 plays reading 2, and reading 3 has 6 frames.
struct SwapRefusalTests {
    enum Point: CaseIterable {
        case marker, followClip

        func place(at frame: Frames, in session: inout Session) throws {
            switch self {
            case .marker: try session.setMarker(Marker(id: "point", name: "point", position: frame, kind: .marker))
            case .followClip:
                try session.setFollowTrack(true, tracks: ["u"])
                try session.place(Clip(id: "point", file: "g", start: frame, offset: 0, length: 1), on: "u")
            }
        }

        func frame(in session: Session) -> Frames? {
            self == .marker ? session.markers["point"]?.position : session.clip("point")?.clip.start
        }
    }

    /// A swap to reading 3 removes the frames 106 to 109. Controls: the swap asks for no point, and the first removed
    /// frame does not count.
    @Test(arguments: Point.allCases, [105, 106, 107, 109, 110] as [Frames])
    func aPointInTheRemovedFramesStopsTheSwap(point: Point, frame: Frames) throws {
        var session = try UnplacedFramesTests.session()
        try point.place(at: frame, in: &session)
        let before = session
        guard frame == 105 || frame == 110 else {
            #expect(throws: SessionError.readingRefused("p", .startWouldMove(frame))) {
                try session.useReading(3, of: "p")
            }
            #expect(session == before)
            return
        }
        try session.useReading(3, of: "p")
        #expect(point.frame(in: session) == (frame == 105 ? 105 : 106))
        try session.useReading(2, of: "p")
        #expect(session == before)
    }

    /// The neighbor covers 107 to 109, so the swap to reading 3 removes 103 to 106, and a point under the neighbor goes
    /// to a frame that is unplaced. Control: the end of the visible range alone gives the frames.
    @Test(arguments: [(108, 104, true), (110, 106, false)] as [(Frames, Frames, Bool)])
    func aPointInTheUnplacedFramesStopsTheSwapBack(frame: Frames, moved: Frames, isRefused: Bool) throws {
        var session = try UnplacedFramesTests.session()
        try UnplacedFramesTests.cover(107..<110, in: &session)
        try Point.marker.place(at: frame, in: &session)
        try session.useReading(3, of: "p")
        #expect(Point.marker.frame(in: session) == moved)
        try session.removeClips(["Z"])

        if isRefused {
            #expect(throws: SessionError.readingRefused("p", .startWouldMove(moved))) {
                try session.useReading(2, of: "p")
            }
        } else {
            try session.useReading(2, of: "p")
            #expect(Point.marker.frame(in: session) == frame)
        }
    }

    /// Control: the track of the swap gives points too.
    @Test func aPartOnAFollowTrackIsNoPointOfItsOwnSwap() throws {
        var session = try UnplacedFramesTests.session()
        try session.split("A", at: 107)
        try session.setFollowTrack(true, tracks: ["t"])
        let before = session
        try session.useReading(3, of: "p")
        try session.useReading(2, of: "p")
        #expect(session.tracks == before.tracks)
    }

    enum Silence: CaseIterable { case atEnd, atStart, behindClip }

    /// The passage "q" on "u" has no clip in 100 to 110, and its silence is there. Controls: only a clip is another
    /// voice, the covered silence of "q" counts, and the ripple of the swap changes "q".
    @Test(arguments: Silence.allCases) func aSwapKeepsThePassageOfAnotherTrack(silence: Silence) throws {
        var session = try UnplacedFramesTests.session()
        let position: Frames = silence == .atStart ? 10 : 0
        let clip = Clip(id: "Q", file: "g", start: position, offset: 700, length: 5)
        var placed = clip
        placed.start = silence == .atStart ? 115 : 90
        placed.link = PassageLink(passage: "q", position: position)
        try session.place(placed, on: "u")
        if silence == .behindClip {
            try session.place(Clip(id: "V", file: "g", start: 95, offset: 0, length: 2), on: "u")
        }
        let readings = [1, 2].map { Reading(number: $0, length: 18, clips: [clip]) }
        session.passages.append(
            try Passage(id: "q", layout: .mono, playing: 2, readings: readings, files: session.files))
        let before = session

        if silence == .behindClip {
            try session.useReading(3, of: "p")
            #expect(session.passages[1] == before.passages[1])
        } else {
            #expect(throws: SessionError.readingRefused("p", .otherVoice("u"))) {
                try session.useReading(3, of: "p")
            }
            #expect(session == before)
            try session.useReading(1, of: "p")
        }
        try session.useReading(2, of: "p")
        #expect(session == before)
    }
}
