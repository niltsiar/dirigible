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

    static func cover(_ range: Range<Frames>, on track: TrackID = "t", in session: inout Session) throws {
        let length = range.upperBound - range.lowerBound
        try session.place(Clip(id: "Z", file: "g", start: range.lowerBound, offset: 200, length: length), on: track)
    }

    /// Reading 1 plays on `track`, and the neighbor that covered the frames of `range` at the swap is gone.
    static func uncovered(_ range: Range<Frames>, on track: TrackID = "t") throws -> Session {
        var session = try Self.session()
        try session.move("A", to: track, start: 100)
        try cover(range, on: track, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        return session
    }

    static func counts(_ session: Session) -> [Frames] {
        session.passages.first.map { [$0.unplacedAtStart, $0.unplacedAtEnd] } ?? []
    }

    /// The place and the file frame of each frame of `clips`. Reading 1 plays the file frames 20 to 29.
    static func frames(_ clips: some Sequence<Clip>) -> [[Int]] {
        clips.flatMap { clip in (0..<clip.length.count).map { [clip.start.count + $0, clip.offset.count + $0] } }
    }

    /// The `places`, which hold the file frames from `frame` on.
    static func frames(at places: Range<Int>, from frame: Int) -> [[Int]] {
        places.map { [$0, frame + $0 - places.lowerBound] }
    }

    /// The file and the file frame of each frame.
    static func media(_ clips: some Sequence<Clip>) -> [String] {
        clips.flatMap { clip in (0..<clip.length.count).map { "\(clip.file) \(clip.offset.count + $0)" } }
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

    /// The passage stays with one reading when a neighbor covers a part of it, and after the neighbor goes. Controls:
    /// the passage goes with the last other reading, and only the listed frames of the first track count.
    @Test(
        arguments: [
            (100..<103, "t", true), (107..<110, "t", true), (100..<103, "t", false), (107..<110, "t", false),
            (100..<103, "u", true), (107..<110, "u", false),
        ] as [(Range<Frames>, TrackID, Bool)])
    func aRemovalKeepsTheFramesThatOnlyTheListHas(cover: Range<Frames>, track: TrackID, isCovered: Bool) throws {
        var session = try isCovered ? Self.session() : Self.uncovered(cover, on: track)
        if isCovered {
            try session.move("A", to: track, start: 100)
            try Self.cover(cover, on: track, in: &session)
        }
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
        case insertAndTrimOut, trimOutAfterRippleTrim

        /// The first 3 frames of reading 1 are unplaced, or the last 3.
        var isAtStart: Bool { ![.trimEndOut, .trimEndIn, .firstPartLast].contains(self) }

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
            case .insertAndTrimOut: ([100, 114, 0, 0], frames(4..<14, 20))
            case .trimOutAfterRippleTrim: ([100, 112, 0, 0], frames(2..<12, 20))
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
            case .insertAndTrimOut:
                try session.rippleInsert(4, at: 102, on: ["t", "u"], naming: [])
                try session.trim(clip.id, to: 105..<114)
            case .trimOutAfterRippleTrim:
                try session.rippleTrim(clip.id, edge: .start, by: -2, on: ["t", "u"], naming: [])
                try session.trim(clip.id, to: 102..<112)
            }
        }
    }

    /// A frame that a clip holds now comes from the clip, and a frame that a trim cut is gone. Controls: the counts hold
    /// with no look at the clips, parts in another order have no unplaced frames, and a ripple trim does not count the
    /// silence before the listed clips.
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
        case trimStartOut, trimStartPast, trimStartOutAndIn, trimStartOverCut, trimStartOverSilence, trimLaterPart
        case trimEndOut, trimEndPast, trimEndOfFirstPart, deleteAfterTrim, slipAndTrimStartOut
        case trimLaterPartPastFirst, trimFirstPartPastLater

        var isAtEnd: Bool {
            [
                .deleteAtEnd, .insertAtEnd, .insertBeforeEnd, .trimEndOut, .trimEndPast, .trimEndOfFirstPart,
                .trimFirstPartPastLater,
            ].contains(self)
        }

        /// The counts after the ripple, the start, the end, and the position of each clip, and the clips and the length
        /// of reading 1 in the list.
        var result: (counts: [Frames], linked: [[Frames]], parts: [[Frames]], length: Frames) {
            switch self {
            case .deleteAtStart: ([1, 0], [[101, 108, 1]], [[0, 22, 1], [1, 23, 7]], 8)
            case .insertAtStart: ([7, 0], [[107, 114, 7]], [[4, 20, 3], [7, 23, 7]], 14)
            case .insertAfterStart: ([3, 0], [[107, 114, 7]], [[0, 20, 3], [7, 23, 7]], 14)
            case .deleteAtEnd: ([0, 1], [[100, 107, 0]], [[0, 20, 7], [7, 27, 1]], 8)
            case .insertAtEnd: ([0, 7], [[100, 107, 0]], [[0, 20, 7], [7, 27, 3]], 14)
            case .insertBeforeEnd: ([0, 3], [[100, 107, 0]], [[0, 20, 7], [11, 27, 3]], 14)
            case .trimStartOut: ([3, 0], [[103, 112, 3]], [[2, 20, 1], [3, 21, 9]], 12)
            case .trimStartPast: ([3, 0], [[103, 115, 3]], [[3, 18, 12]], 15)
            case .trimStartOutAndIn: ([3, 0], [[103, 109, 3]], [[2, 20, 1], [3, 24, 6]], 9)
            case .trimStartOverCut: ([4, 0], [[104, 112, 4]], [[2, 20, 2], [4, 22, 8]], 12)
            case .trimStartOverSilence: ([7, 0], [[107, 116, 7]], [[6, 20, 1], [7, 21, 9]], 16)
            case .trimLaterPart:
                ([3, 0], [[103, 105, 3], [105, 111, 5]], [[0, 20, 3], [3, 23, 2], [5, 24, 6]], 11)
            case .trimEndOut: ([0, 3], [[100, 109, 0]], [[0, 20, 9], [9, 29, 1]], 12)
            case .trimEndPast: ([0, 3], [[100, 112, 0]], [[0, 20, 12]], 15)
            case .trimEndOfFirstPart:
                ([0, 3], [[100, 105, 0], [105, 108, 5]], [[0, 20, 5], [5, 24, 3], [8, 27, 3]], 11)
            case .deleteAfterTrim: ([5, 0], [[105, 113, 5]], [[4, 20, 1], [5, 22, 8]], 13)
            case .slipAndTrimStartOut: ([3, 0], [[103, 112, 3]], [[0, 20, 3], [3, 24, 9]], 12)
            case .trimLaterPartPastFirst:
                ([3, 0], [[103, 105, 3], [105, 113, 5]], [[1, 20, 2], [3, 23, 2], [5, 22, 8]], 13)
            case .trimFirstPartPastLater:
                ([0, 3], [[100, 108, 0], [108, 111, 8]], [[0, 20, 8], [8, 24, 3], [11, 28, 2]], 14)
            }
        }

        func apply(to session: inout Session) throws {
            let both: [TrackID] = ["t", "u"]
            let clip = try #require(ReadingUseTests.clips(session, linked: true).first).id
            switch self {
            case .deleteAtStart: try session.rippleDelete(100..<102, on: both, naming: [])
            case .insertAtStart: try session.rippleInsert(4, at: 102, on: both, naming: [])
            case .insertAfterStart: try session.rippleInsert(4, at: 103, on: both, naming: [])
            case .deleteAtEnd: try session.rippleDelete(108..<110, on: both, naming: [])
            case .insertAtEnd: try session.rippleInsert(4, at: 108, on: both, naming: [])
            case .insertBeforeEnd: try session.rippleInsert(4, at: 107, on: both, naming: [])
            case .trimStartOut: try session.rippleTrim(clip, edge: .start, by: -2, on: both, naming: [])
            case .trimStartPast: try session.rippleTrim(clip, edge: .start, by: -5, on: both, naming: [])
            case .trimStartOutAndIn:
                try session.rippleTrim(clip, edge: .start, by: -2, on: both, naming: [])
                try session.rippleTrim(clip, edge: .start, by: 3, on: both, naming: [])
            case .trimStartOverCut:
                try session.trim(clip, to: 104..<110)
                try session.rippleTrim(clip, edge: .start, by: -2, on: both, naming: [])
            case .trimStartOverSilence:
                try session.rippleInsert(4, at: 102, on: both, naming: [])
                try session.rippleTrim(clip, edge: .start, by: -2, on: both, naming: [])
            case .trimLaterPart:
                let later = try session.split(clip, at: 105)
                try session.rippleTrim(later, edge: .start, by: -1, on: both, naming: [])
            case .trimEndOut: try session.rippleTrim(clip, edge: .end, by: 2, on: both, naming: [])
            case .trimEndPast: try session.rippleTrim(clip, edge: .end, by: 5, on: both, naming: [])
            case .trimEndOfFirstPart:
                try session.split(clip, at: 104)
                try session.rippleTrim(clip, edge: .end, by: 1, on: both, naming: [])
            case .slipAndTrimStartOut:
                try session.slip([clip], by: 3)
                try session.rippleTrim(clip, edge: .start, by: -2, on: both, naming: [])
            case .deleteAfterTrim:
                try session.rippleInsert(4, at: 102, on: both, naming: [])
                try session.trim(clip, to: 105..<114)
                try session.rippleDelete(105..<106, on: both, naming: [])
            case .trimLaterPartPastFirst:
                let later = try session.split(clip, at: 105)
                try session.rippleTrim(later, edge: .start, by: -3, on: both, naming: [])
            case .trimFirstPartPastLater:
                try session.split(clip, at: 104)
                try session.rippleTrim(clip, edge: .end, by: 4, on: both, naming: [])
            }
        }
    }

    /// A deleted frame is a cut of the user. Silence in the unplaced frames goes outside the listed clips. Listed clips
    /// that go on into a longer clip stay next to it, without the frames that it plays. Controls: a ripple keeps the
    /// counts, an insert puts its silence between the listed clips, the listed clips stay when a clip gets longer, and
    /// the frames that a clip plays over another part leave the list too.
    @Test(arguments: Ripple.allCases) func aRippleChangesTheUnplacedFrames(ripple: Ripple) throws {
        var session = try Self.uncovered(ripple.isAtEnd ? 107..<110 : 100..<103)
        try ripple.apply(to: &session)
        let result = ripple.result
        let reading = try PassageRippleTests.listed(session)
        #expect(Self.counts(session) == result.counts)
        #expect(PassageRippleTests.linked(session) == result.linked)
        #expect(PassageRippleTests.parts(reading) == result.parts)
        #expect(reading.length == result.length)
        _ = try session.checkedData()

        let later = session.clip("Y")?.clip.start
        try session.useReading(2, of: "p")
        #expect(session.clip("Y")?.clip.start == 110)
        try session.useReading(1, of: "p")
        #expect(Self.placed(session) == Self.frames(reading.clips).map { [100 + $0[0], $0[1]] })
        #expect(session.clip("Y")?.clip.start == later)
    }

    /// The neighbor covers the first 3 frames of the reading that plays, and no swap counted them. Control: only
    /// the listed clips of the unplaced frames move.
    @Test func aRippleTrimTakesTheFramesUnderTheNeighbor() throws {
        var session = try Self.session()
        try Self.cover(100..<103, in: &session)
        try session.rippleTrim("A", edge: .start, by: -2, on: ["t", "u"], naming: [])
        #expect(PassageRippleTests.linked(session) == [[103, 112, 3]])
        #expect(try PassageRippleTests.parts(PassageRippleTests.listed(session)) == [[2, 500, 1], [3, 501, 9]])
        #expect(Self.counts(session) == [0, 0])

        let use = try session.useReading(1, of: "p")
        #expect([use.coveredAtStart, use.coveredAtEnd, use.moved] == [3, 0, -2])
    }

    /// The clip is 2 frames away from the neighbor, and a ripple trim gives it 1 of them. So 1 listed frame has no cover
    /// after the trim. Control: the trim changes no count of 0.
    @Test(arguments: [.start, .end] as [Fades.Edge])
    func aRippleTrimKeepsAFrameThatLosesItsCover(edge: Fades.Edge) throws {
        let isAtStart = edge == .start
        var session = try Self.session()
        try Self.cover(isAtStart ? 100..<103 : 107..<110, in: &session)
        try session.trim("A", to: isAtStart ? 105..<110 : 100..<105)
        try session.rippleTrim("A", edge: edge, by: isAtStart ? -1 : 1, on: ["t", "u"], naming: [])
        let parts: [[Frames]] = isAtStart ? [[1, 500, 3], [5, 504, 6]] : [[0, 500, 6], [7, 507, 3]]
        #expect(Self.counts(session) == (isAtStart ? [4, 0] : [0, 4]))
        #expect(try PassageRippleTests.parts(PassageRippleTests.listed(session)) == parts)

        try session.useReading(1, of: "p")
        try session.useReading(2, of: "p")
        let (clip, uncovered) =
            isAtStart
            ? (Self.frames(at: 105..<111, from: 504), [[103, 502]])
            : (Self.frames(at: 100..<106, from: 500), [[107, 507]])
        #expect(Self.placed(session) == (isAtStart ? uncovered + clip : clip + uncovered))
    }

    /// Reading 1 is two parts of one file, and some frames are in both of them. The second part starts at the frame
    /// `offset` of the file.
    static func copied(first: Frames, offset: Frames, second: Frames) -> [Clip] {
        [
            Clip(id: "old", file: "h", start: 0, offset: 20, length: first),
            Clip(id: "copy", file: "h", start: first, offset: offset, length: second),
        ]
    }

    /// A copy before or after its longer source, and a loop. Control: the list leaves out each frame that a clip plays.
    @Test(
        arguments: [
            (3, 20, 7, 100..<103), (7, 24, 3, 107..<110), (5, 20, 5, 100..<103), (5, 22, 3, 107..<110),
        ] as [(Frames, Frames, Frames, Range<Frames>)])
    func aCoveredCopyComesBackWhole(first: Frames, offset: Frames, second: Frames, cover: Range<Frames>) throws {
        let parts = Self.copied(first: first, offset: offset, second: second)
        var session = try ReadingUseTests.session(old: parts, length: first + second)
        try Self.cover(cover, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        try session.useReading(2, of: "p")
        #expect(Self.frames(session.passages[0].readings[0].clips) == Self.frames(parts))
    }

    /// The clip takes the last 2 of the 3 listed frames, and the second part of the loop plays them too. Control: the
    /// list leaves out each frame that a clip plays.
    @Test func aRippleTrimKeepsTheOtherPartOfALoop() throws {
        var session = try ReadingUseTests.session(old: Self.copied(first: 5, offset: 20, second: 5))
        try Self.cover(100..<103, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
        try session.rippleTrim(clip.id, edge: .start, by: -2, on: ["t", "u"], naming: [])
        #expect(
            try PassageRippleTests.parts(PassageRippleTests.listed(session)) == [[2, 20, 1], [3, 21, 4], [7, 20, 5]])
    }
}
