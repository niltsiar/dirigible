import Testing

@testable import DirigibleCore

/// The frames that a swap did not place, because a neighbor covered them (decision 0090, C18). No clip of the timeline
/// has them, so a swap back that reads only the clips loses them.
struct UnplacedFramesTests {
    /// The session of `ReadingUseTests` with a reading 3 of 6 frames. Reading 2 plays.
    static func session() throws -> Session {
        var session = try ReadingUseTests.session()
        let third = Clip(id: "third", file: "h", start: 0, offset: 40, length: 6)
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: session.passages[0].readings + [Reading(number: 3, length: 6, clips: [third])],
                files: session.files)
        ]
        return session
    }

    static func cover(_ range: Range<Frames>, in session: inout Session) throws {
        let length = range.upperBound - range.lowerBound
        try session.place(Clip(id: "Z", file: "g", start: range.lowerBound, offset: 200, length: length), on: "t")
    }

    /// Reading 1 plays, and the neighbor that covered the frames of `range` at the swap is gone.
    static func uncovered(_ range: Range<Frames>) throws -> Session {
        var session = try Self.session()
        try cover(range, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        return session
    }

    static func counts(_ session: Session) -> [Frames] {
        [session.passages[0].unplacedAtStart, session.passages[0].unplacedAtEnd]
    }

    /// The place and the file frame of each frame of `clips`. Reading 1 plays the file frames 20 to 29.
    static func frames(_ clips: some Sequence<Clip>) -> [[Int]] {
        clips.flatMap { clip in (0..<clip.length.count).map { [clip.start.count + $0, clip.offset.count + $0] } }
    }

    /// The `places`, which hold the file frames from `frame` on.
    static func frames(at places: Range<Int>, from frame: Int) -> [[Int]] {
        places.map { [$0, frame + $0 - places.lowerBound] }
    }

    static func placed(_ session: Session) -> [[Int]] { frames(ReadingUseTests.clips(session, linked: true)) }

    /// Control: the swap does not store the counts.
    @Test(arguments: [100..<103, 107..<110] as [Range<Frames>])
    func aReadingComesBackWholeAfterTheNeighborGoes(cover: Range<Frames>) throws {
        var session = try Self.session()
        try Self.cover(cover, in: &session)
        try session.useReading(1, of: "p")
        #expect(Self.counts(session) == (cover.lowerBound == 100 ? [3, 0] : [0, 3]))
        _ = try session.checkedData()
        try session.removeReading(3, of: "p")
        try session.removeClips(["Z"])

        try session.useReading(2, of: "p")
        #expect(Self.counts(session) == [0, 0])
        #expect(Self.frames(session.passages[0].readings[0].clips) == Self.frames(at: 0..<10, from: 20))
        try session.useReading(1, of: "p")
        #expect(Self.placed(session) == Self.frames(at: 100..<110, from: 20))
    }

    /// The passage stays with one reading when a neighbor covers a part of it, and after the neighbor goes. Control: the
    /// passage goes with the last other reading.
    @Test(arguments: [100..<103, 107..<110] as [Range<Frames>], [true, false])
    func aRemovalKeepsTheFramesThatOnlyTheListHas(cover: Range<Frames>, isCovered: Bool) throws {
        var session = try isCovered ? Self.session() : Self.uncovered(cover)
        if isCovered { try Self.cover(cover, in: &session) }
        let before = session
        let reading = try PassageRippleTests.listed(session)
        for number in 1...3 where number != reading.number { try session.removeReading(number, of: "p") }

        #expect(session.passages.map(\.readings) == [[reading]])
        #expect(Self.counts(session) == Self.counts(before))
        #expect(session.tracks == before.tracks)
        _ = try session.checkedData()
    }

    /// The clip plays each frame of the list after the trim. Control: the count of the unplaced frames decides.
    @Test func aRemovalRemovesThePassageWhenTheListHasNoFrame() throws {
        var session = try Self.uncovered(100..<103)
        let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
        try session.rippleTrim(clip.id, edge: .start, by: -3, on: ["t", "u"], naming: [])
        for number in 2...3 { try session.removeReading(number, of: "p") }
        #expect(session.passages.isEmpty)
        #expect(ReadingUseTests.clips(session, linked: true).isEmpty)
    }

    enum Edit: CaseIterable {
        case coverLess, trimStartOut, trimStartIn, lastPartFirst, trimEndOut, trimEndIn, firstPartLast

        /// The first 3 frames of reading 1 are unplaced, or the last 3.
        var isAtStart: Bool { [.coverLess, .trimStartOut, .trimStartIn, .lastPartFirst].contains(self) }

        /// The range after the edit, with its covered frames, and the frames of reading 1 in the list after a swap to
        /// reading 2.
        var result: (range: [Frames], listed: [[Int]]) {
            let frames = UnplacedFramesTests.frames(at:from:)
            let whole = frames(0..<10, 20)
            return switch self {
            case .coverLess: ([100, 110, 1, 0], whole)
            case .trimStartOut, .trimEndOut: ([100, 110, 0, 0], whole)
            case .trimStartIn: ([100, 110, 0, 0], frames(0..<3, 20) + frames(4..<10, 24))
            case .trimEndIn: ([100, 110, 0, 0], frames(0..<6, 20) + frames(7..<10, 27))
            case .lastPartFirst:
                ([93, 106, 3, 0], frames(0..<3, 20) + frames(3..<7, 26) + frames(10..<13, 23))
            case .firstPartLast:
                ([104, 115, 0, 3], frames(0..<3, 24) + frames(4..<8, 20) + frames(8..<11, 27))
            }
        }

        func apply(to session: inout Session) throws {
            let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
            switch self {
            case .coverLess: try UnplacedFramesTests.cover(100..<101, in: &session)
            case .trimStartOut: try session.trim(clip.id, to: 101..<110)
            case .trimStartIn: try session.trim(clip.id, to: 104..<110)
            case .trimEndOut: try session.trim(clip.id, to: 100..<109)
            case .trimEndIn: try session.trim(clip.id, to: 100..<106)
            case .lastPartFirst: try session.move(session.split(clip.id, at: 106), to: "t", start: 96)
            case .firstPartLast:
                try session.split(clip.id, at: 104)
                try session.move(clip.id, to: "t", start: 108)
            }
        }
    }

    /// A frame that a clip holds now comes from the clip, and a frame that a trim cut is gone. Controls: the counts hold
    /// with no look at the clips, and parts in another order have no unplaced frames.
    @Test(arguments: Edit.allCases) func anEditKeepsTheUnplacedFramesInTheList(edit: Edit) throws {
        var session = try Self.uncovered(edit.isAtStart ? 100..<103 : 107..<110)
        try edit.apply(to: &session)
        let result = edit.result
        #expect(try PassageRangeTests.range(session) == result.range)

        try session.useReading(2, of: "p")
        #expect(Self.counts(session) == [result.range[2], result.range[3]])
        #expect(Self.frames(session.passages[0].readings[0].clips) == result.listed)
        _ = try session.checkedData()

        try session.useReading(1, of: "p")
        let length = (result.range[1] - result.range[0]).count
        let shown = result.listed.filter { $0[0] >= result.range[2].count && $0[0] < length - result.range[3].count }
        #expect(Self.placed(session) == shown.map { [result.range[0].count + $0[0], $0[1]] })
    }

    enum Ripple: CaseIterable {
        case deleteAtStart, insertAtStart, insertAfterStart, deleteAtEnd, insertAtEnd, insertBeforeEnd

        /// The counts after the ripple, the start, the end, and the position of the clip, and the clips and the length of
        /// reading 1 in the list.
        var result: (counts: [Frames], linked: [Frames], parts: [[Frames]], length: Frames) {
            switch self {
            case .deleteAtStart: ([1, 0], [101, 108, 1], [[0, 22, 1], [1, 23, 7]], 8)
            case .insertAtStart: ([7, 0], [107, 114, 7], [[0, 20, 2], [6, 22, 1], [7, 23, 7]], 14)
            case .insertAfterStart: ([3, 0], [107, 114, 7], [[0, 20, 3], [7, 23, 7]], 14)
            case .deleteAtEnd: ([0, 1], [100, 107, 0], [[0, 20, 7], [7, 27, 1]], 8)
            case .insertAtEnd: ([0, 7], [100, 107, 0], [[0, 20, 7], [7, 27, 1], [12, 28, 2]], 14)
            case .insertBeforeEnd: ([0, 3], [100, 107, 0], [[0, 20, 7], [11, 27, 3]], 14)
            }
        }

        func apply(to session: inout Session) throws {
            let both: [TrackID] = ["t", "u"]
            switch self {
            case .deleteAtStart: try session.rippleDelete(100..<102, on: both, naming: [])
            case .insertAtStart: try session.rippleInsert(4, at: 102, on: both, naming: [])
            case .insertAfterStart: try session.rippleInsert(4, at: 103, on: both, naming: [])
            case .deleteAtEnd: try session.rippleDelete(108..<110, on: both, naming: [])
            case .insertAtEnd: try session.rippleInsert(4, at: 108, on: both, naming: [])
            case .insertBeforeEnd: try session.rippleInsert(4, at: 107, on: both, naming: [])
            }
        }
    }

    /// A deleted frame is a cut of the user. Silence inside the unplaced frames is a part of them. Controls: a ripple
    /// keeps the counts, and an insert does not split the clip in the list.
    @Test(arguments: Ripple.allCases) func aRippleChangesTheUnplacedFrames(ripple: Ripple) throws {
        let isAtStart = [.deleteAtStart, .insertAtStart, .insertAfterStart].contains(ripple)
        var session = try Self.uncovered(isAtStart ? 100..<103 : 107..<110)
        try ripple.apply(to: &session)
        let result = ripple.result
        let reading = try PassageRippleTests.listed(session)
        #expect(Self.counts(session) == result.counts)
        #expect(PassageRippleTests.linked(session) == [result.linked])
        #expect(PassageRippleTests.parts(reading) == result.parts)
        #expect(reading.length == result.length)
        _ = try session.checkedData()

        try session.useReading(2, of: "p")
        try session.useReading(1, of: "p")
        #expect(Self.placed(session) == Self.frames(reading.clips).map { [100 + $0[0], $0[1]] })
    }
}
