import Testing

@testable import DirigibleCore

/// A swap that keeps the time, and the use of the reading that plays (decision 0090, C18 and C19). The session is that of
/// `UnplacedFramesTests`: the passage at 100 to 110 plays reading 2, readings 1 and 2 have 10 frames, and reading 3 has 6.
struct KeepTimeTests {
    /// The file, the first file frame, and the length of each reading.
    static let readings: [Int: (file: FileID, first: Int, length: Int)] = [
        1: ("h", 20, 10), 2: ("f", 500, 10), 3: ("h", 40, 6),
    ]

    /// Another voice in the passage, and a marker there.
    static func addVoice(markerAt frame: Frames, to session: inout Session) throws {
        try session.place(Clip(id: "V", file: "g", start: 103, offset: 0, length: 5), on: "u")
        try session.setMarker(Marker(id: "point", name: "point", position: frame, kind: .marker))
    }

    /// The clips of each track that are in no passage.
    static func others(_ session: Session) -> [[Clip]] {
        session.tracks.indices.map { ReadingUseTests.clips(session, on: $0, linked: false) }
    }

    /// What plays when a reading has its first frame at 100.
    static func sound(_ reading: Int, at places: Range<Int>) throws -> [String] {
        let (file, first, _) = try #require(readings[reading])
        return places.map { "\($0) \(file) \(first + $0 - 100)" }
    }

    static func sound(_ session: Session, of id: PassageID = "p") -> [String] {
        ReadingUseTests.sound(session.tracks[0].clips.filter { $0.link?.passage == id })
    }

    @Test func aSwapThatKeepsTheTimeMovesNothing() throws {
        var session = try UnplacedFramesTests.session()
        try Self.addVoice(markerAt: 107, to: &session)
        let before = session

        let use = try session.useReading(3, of: "p", keepingTime: true)
        #expect(use == ReadingUse(coveredAtStart: 0, coveredAtEnd: 0, moved: 0))
        #expect(try Self.sound(session) == Self.sound(3, at: 100..<106))
        #expect(Self.others(session) == Self.others(before) && session.markers == before.markers)
        _ = try session.checkedData()

        try session.useReading(2, of: "p", keepingTime: true)
        #expect(session == before)
    }

    enum Order: CaseIterable {
        case neighborGoes, neighborGoesAndKeep, neighborTrimmed, neighborDragged, roomUnderTheNeighbor
        case normalSwapAfter, onlyTheStartFits, deleteNeighbor, deleteInside, deleteUncovered, insertAtNeighbor
        case rippleTrimOut, onlyReading, plainTake, plainTakeGoes, trimThenSwap

        /// The reading that plays at the end, its places, the counts of its unplaced frames, the start of the clip
        /// after the passage, and the file frames that a delete or a trim cut from a reading.
        var result: (reading: Int, places: Range<Int>, counts: [Frames], later: Frames, cut: [Int: Int]) {
            switch self {
            case .neighborGoes, .neighborGoesAndKeep, .neighborDragged, .plainTakeGoes:
                (2, 100..<110, [0, 0], 110, [:])
            case .neighborTrimmed: (2, 100..<108, [0, 2], 110, [:])
            case .roomUnderTheNeighbor: (3, 100..<106, [0, 0], 110, [:])
            case .normalSwapAfter: (1, 100..<110, [0, 0], 114, [:])
            case .onlyTheStartFits: (3, 100..<102, [0, 4], 110, [:])
            case .deleteNeighbor: (2, 100..<106, [0, 4], 106, [:])
            case .deleteInside: (2, 100..<105, [0, 4], 109, [2: 504])
            case .deleteUncovered: (2, 100..<106, [0, 3], 109, [2: 506])
            case .insertAtNeighbor: (2, 100..<110, [0, 0], 114, [:])
            case .rippleTrimOut: (2, 100..<107, [0, 4], 111, [:])
            case .onlyReading: (1, 100..<110, [0, 0], 110, [:])
            case .plainTake: (2, 100..<107, [0, 3], 110, [:])
            case .trimThenSwap: (1, 100..<110, [0, 0], 114, [3: 40])
            }
        }

        func apply(to session: inout Session) throws {
            switch self {
            case .normalSwapAfter, .trimThenSwap: try session.useReading(3, of: "p", keepingTime: true)
            case .roomUnderTheNeighbor, .plainTake, .plainTakeGoes:
                try UnplacedFramesTests.cover(107..<110, in: &session)
            case .onlyTheStartFits: try UnplacedFramesTests.cover(102..<110, in: &session)
            case .onlyReading:
                try UnplacedFramesTests.cover(100..<103, in: &session)
                try session.useReading(1, of: "p")
            default:
                // Reading 2 has 4 frames more than the room before the neighbor.
                try session.useReading(3, of: "p", keepingTime: true)
                try UnplacedFramesTests.cover(106..<110, in: &session)
                try session.useReading(2, of: "p", keepingTime: true)
            }
            switch self {
            case .neighborGoes, .neighborGoesAndKeep:
                try session.removeClips(["Z"])
                try session.useReading(2, of: "p", keepingTime: self == .neighborGoesAndKeep)
            case .neighborTrimmed:
                try session.trim("Z", to: 108..<110)
                try session.useReading(2, of: "p")
            case .neighborDragged:
                try session.move("Z", to: "t", start: 210)
                try session.useReading(2, of: "p")
            case .roomUnderTheNeighbor: try session.useReading(3, of: "p", keepingTime: true)
            case .normalSwapAfter: try session.useReading(1, of: "p")
            case .onlyTheStartFits:
                #expect(throws: SessionError.readingRefused("p", .covered(3))) { try session.useReading(3, of: "p") }
                try session.useReading(3, of: "p", keepingTime: true)
            case .deleteNeighbor: try session.rippleDelete(106..<110, on: ["t", "u"], naming: [])
            case .deleteInside: try session.rippleDelete(104..<105, on: ["t", "u"], naming: [])
            case .deleteUncovered:
                try session.removeClips(["Z"])
                try session.rippleDelete(106..<107, on: ["t", "u"], naming: [])
            case .insertAtNeighbor:
                try session.rippleInsert(4, at: 106, on: ["t", "u"], naming: [])
                try session.useReading(2, of: "p")
            case .rippleTrimOut: try session.rippleTrim("A", edge: .end, by: 1, on: ["t", "u"], naming: [])
            case .onlyReading:
                try session.removeClips(["Z"])
                for number in 2...3 { try session.removeReading(number, of: "p") }
                try session.useReading(1, of: "p")
            case .plainTake: try session.useReading(2, of: "p")
            case .plainTakeGoes:
                try session.useReading(2, of: "p")
                try session.removeClips(["Z"])
                try session.useReading(2, of: "p")
            case .trimThenSwap:
                try session.trim("third", to: 101..<106)
                try session.useReading(1, of: "p")
            }
        }
    }

    /// Each frame is on the timeline or in the list, one time, unless an edit cut it. Controls: a swap that keeps the time
    /// takes the covered frames of the old reading, and a delete cuts the unplaced frames under a neighbor.
    @Test(arguments: Order.allCases) func anOrderOfEditsKeepsEachFrame(order: Order) throws {
        var session = try UnplacedFramesTests.session()
        try order.apply(to: &session)
        let (reading, places, counts, later, cut) = order.result
        let passage = session.passages[0]
        #expect(passage.playing == reading)
        let sound =
            try order == .deleteInside
            ? Self.sound(2, at: 100..<104) + ["104 f 505"] : Self.sound(reading, at: places)
        #expect(Self.sound(session) == sound)
        #expect(UnplacedFramesTests.counts(session) == counts)
        #expect(session.clip("Y")?.clip.start == later)
        for reading in passage.readings {
            let (file, first, length) = try #require(Self.readings[reading.number])
            let frames = (first..<(first + length)).filter { $0 != cut[reading.number] }
            #expect(
                UnplacedFramesTests.media(reading.clips) == frames.map { "\(file) \($0)" },
                "the list of reading \(reading.number)")
        }
        _ = try session.checkedData()
    }

    /// The passage "q" comes directly after reading 3, and the first `silence` frames of its reading 2 are silent.
    /// Reading 2 of "p" plays over that silence, so a swap of "q" gets the frames after it.
    @Test(arguments: [0, 2] as [Frames]) func aPassageRightAfterKeepsItsPlaces(silence: Frames) throws {
        var session = try UnplacedFramesTests.session()
        try session.useReading(3, of: "p", keepingTime: true)
        let clip = Clip(id: "Q", file: "f", start: silence, offset: 700, length: 4 - silence)
        var placed = clip
        placed.start = 106 + silence
        placed.link = PassageLink(passage: "q", position: silence)
        try session.place(placed, on: "t")
        let other = Reading(
            number: 1, length: 4, clips: [Clip(id: "R", file: "h", start: 0, offset: 60, length: 4)])
        session.passages.append(
            try Passage(
                id: "q", layout: .mono, playing: 2,
                readings: [other, Reading(number: 2, length: 4, clips: [clip])], files: session.files))

        try session.useReading(2, of: "p", keepingTime: true)
        try session.useReading(1, of: "q", keepingTime: true)
        let heard = (silence.count..<4).map { "\(106 + $0) h \(60 + $0)" }
        #expect(Self.sound(session, of: "q") == heard)
        #expect(try Self.sound(session) == Self.sound(2, at: 100..<(106 + silence.count)))
        #expect([session.passages[1].unplacedAtStart, session.passages[1].unplacedAtEnd] == [silence, 0])

        try session.useReading(3, of: "p", keepingTime: true)
        #expect(Self.sound(session, of: "q") == heard)
        #expect(session.passages[1].playingReading == other)
        #expect(UnplacedFramesTests.frames(session.passages[0].readings[1].clips) == (0..<10).map { [$0, 500 + $0] })
        _ = try session.checkedData()
    }

    /// The last 3 frames of reading 1 are unplaced, and a trim cut its first one. Control: the reading comes from the
    /// list as it was before the trim.
    @Test(arguments: [false, true])
    func aUseOfTheReadingThatPlaysGivesItsUnplacedFramesBack(keepingTime: Bool) throws {
        var session = try UnplacedFramesTests.uncovered(107..<110)
        let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
        try session.trim(clip.id, to: 101..<107)
        try Self.addVoice(markerAt: 108, to: &session)
        let before = session

        let use = try session.useReading(1, of: "p", keepingTime: keepingTime)
        #expect(use == ReadingUse(coveredAtStart: 0, coveredAtEnd: 0, moved: 0))
        #expect(try Self.sound(session) == Self.sound(1, at: 101..<110))
        #expect(UnplacedFramesTests.counts(session) == [0, 0])
        #expect(Self.others(session) == Self.others(before) && session.markers == before.markers)
        _ = try session.checkedData()
    }

    enum State: CaseIterable { case twoTracks, foreignClip, covered }

    @Test(arguments: State.allCases, [false, true])
    func aRefusalIsTheSameInBothForms(state: State, keepingTime: Bool) throws {
        var session = try UnplacedFramesTests.session()
        let fault: SessionError.ReadingFault
        switch state {
        case .twoTracks:
            try session.move(session.split("A", at: 105), to: "u", start: 105)
            fault = .twoTracks
        case .foreignClip:
            try UnplacedFramesTests.cover(104..<106, in: &session)
            fault = .foreignClip("Z")
        case .covered:
            try UnplacedFramesTests.cover(100..<106, in: &session)
            fault = .covered(3)
        }
        let before = session
        // The reading that plays has a frame that no neighbor covers.
        for number in state == .covered ? [3] : [2, 3] {
            #expect(throws: SessionError.readingRefused("p", fault), "reading \(number)") {
                try session.useReading(number, of: "p", keepingTime: keepingTime)
            }
        }
        #expect(session == before)
    }

    /// The swap to reading 3 moved the marker under the neighbor from 108 to 104. The use sets new counts, so the swap back
    /// does not know that it moved a point there. No audio is lost.
    @Test func aUseForgetsThePlaceOfThePointsUnderTheNeighbor() throws {
        var session = try UnplacedFramesTests.session()
        try UnplacedFramesTests.cover(107..<110, in: &session)
        try session.setMarker(Marker(id: "point", name: "point", position: 108, kind: .marker))
        try session.useReading(3, of: "p")
        try session.removeClips(["Z"])
        try session.useReading(3, of: "p")
        try session.useReading(2, of: "p")
        #expect(session.markers["point"]?.position == 104)
        #expect(try Self.sound(session) == Self.sound(2, at: 100..<110))
    }

    /// Edits that no table has. Control: the swap moves the later audio.
    @Test func aSwapBackThatKeepsTheTimeGivesTheSameAudioAfterRandomEdits() throws {
        var random = SplitMix(seed: 92)
        var (swaps, covered, longer) = (0, 0, 0)
        for step in 0..<1_000 {
            let length = Frames(Int.random(in: 4...12, using: &random))
            var old = ReadingUseTests.old
            old.length = length
            var session = try ReadingUseTests.session(old: [old], length: length)
            for _ in 0..<Int.random(in: 0...6, using: &random) {
                ReadingUseTests.randomEdit(&session, using: &random)
            }
            let before = session
            guard let use = try? session.useReading(1, of: "p", keepingTime: true) else {
                try #require(session == before, "case \(step): a refusal changes nothing")
                continue
            }
            swaps += 1
            if use.coveredAtStart + use.coveredAtEnd > 0 { covered += 1 }
            if length > 10 { longer += 1 }
            _ = try session.checkedData()
            let isKept = Self.others(session) == Self.others(before)
            try #require(isKept && use.moved == 0, "case \(step): the other clips")

            try session.useReading(2, of: "p", keepingTime: true)
            let isEqual = ReadingUseTests.unlinked(session) == ReadingUseTests.unlinked(before)
            try #require(isEqual, "case \(step): the swap back")
            let isWhole = ReadingUseTests.sound(session.passages[0].readings[0].clips) == ReadingUseTests.sound([old])
            try #require(isWhole, "case \(step): reading 1 in the list")
        }
        #expect(min(swaps, covered, longer) >= 100, "\(swaps) swaps, \(covered) covered, \(longer) longer")
    }
}
