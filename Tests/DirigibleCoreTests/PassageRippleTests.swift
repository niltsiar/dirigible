import Foundation
import Testing

@testable import DirigibleCore

/// A ripple edit of a passage (decision 0090, C6 and C18). With a wrong length in the list, a swap moves the later
/// audio to a wrong frame. The session is that of `ReadingUseTests`.
struct PassageRippleTests {
    /// The start, the end, and the position of each clip with a link to the passage.
    static func linked(_ session: Session, _ id: PassageID = "p") -> [[Frames]] {
        session.tracks.flatMap(\.clips).compactMap { clip in
            clip.link.flatMap { $0.passage == id ? [clip.start, clip.end, $0.position] : nil }
        }
    }

    /// The reading of the list that plays.
    static func listed(_ session: Session, _ id: PassageID = "p") throws -> Reading {
        let passage = try #require(session.passages.first { $0.id == id })
        return try #require(passage.readings.first { $0.number == passage.playing })
    }

    /// The start, the file frame, and the length of each clip of a reading.
    static func parts(_ reading: Reading) -> [[Frames]] { reading.clips.map { [$0.start, $0.offset, $0.length] } }

    /// The passage "q" has the clip "Q" at 110 to 120 on `track`, and its two readings are equal.
    static func addPassage(on track: TrackID, to session: inout Session) throws {
        let clip = Clip(id: "Q", file: "g", start: 0, offset: 700, length: 10)
        var placed = clip
        placed.start = 110
        placed.link = PassageLink(passage: "q", position: 0)
        try session.place(placed, on: track)
        let readings = [1, 2].map { Reading(number: $0, length: 10, clips: [clip]) }
        session.passages.append(
            try Passage(id: "q", layout: .mono, playing: 2, readings: readings, files: session.files))
    }

    enum Edit: CaseIterable {
        case trimEnd, trimStart, trimEndOut, trimStartOut, trimNeighbor
        case deleteOverStart, deleteOverEnd, deleteInside, deleteTwoRanges, deleteUnderNeighbor
        case insertInside, insertBesideCover, insertAtStart, insertAtEnd, insertAtCoveredFrame
        case ownTrackOnly, otherTrackOnly, followTrack, trimOtherTrack

        /// The linked clips after the edit, and the clips and the length of reading 2 in the list. Then a swap to
        /// reading 1: the covered frames at each end and the move, and the starts of "Y" and "W" and the marker.
        var result: (linked: [[Frames]], parts: [[Frames]], length: Frames, use: [Frames], later: [Frames]) {
            switch self {
            case .trimEnd: ([[100, 107, 0]], [[0, 500, 7]], 7, [0, 0, 3], [110, 300, 300])
            case .trimStart: ([[100, 107, 0]], [[0, 503, 7]], 7, [0, 0, 3], [110, 300, 300])
            case .trimEndOut: ([[100, 112, 0]], [[0, 500, 12]], 12, [0, 0, -2], [110, 300, 300])
            case .trimStartOut: ([[100, 112, 0]], [[0, 498, 12]], 12, [0, 0, -2], [110, 300, 300])
            case .trimNeighbor: ([[100, 107, 0]], [[0, 500, 7], [7, 509, 1]], 8, [0, 1, 2], [110, 300, 300])
            case .deleteOverStart: ([[97, 105, 0]], [[0, 502, 8]], 8, [0, 0, 2], [107, 297, 297])
            case .deleteOverEnd: ([[100, 108, 0]], [[0, 500, 8]], 8, [0, 0, 2], [110, 297, 297])
            case .deleteInside:
                ([[100, 103, 0], [103, 108, 3]], [[0, 500, 3], [3, 505, 5]], 8, [0, 0, 2], [110, 300, 300])
            case .deleteTwoRanges:
                (
                    [[100, 102, 0], [102, 104, 2], [104, 107, 4]], [[0, 500, 2], [2, 504, 2], [4, 507, 3]], 7,
                    [0, 0, 3], [110, 300, 300]
                )
            case .deleteUnderNeighbor:
                ([[100, 107, 0]], [[0, 500, 7], [7, 507, 1], [8, 509, 1]], 9, [0, 2, 1], [110, 300, 300])
            case .insertInside:
                ([[100, 105, 0], [109, 114, 9]], [[0, 500, 5], [9, 505, 5]], 14, [0, 0, -4], [110, 300, 300])
            case .insertBesideCover:
                (
                    [[100, 103, 0], [107, 111, 7]], [[0, 500, 3], [7, 503, 4], [11, 507, 3]], 14, [0, 3, -4],
                    [110, 300, 300]
                )
            case .insertAtStart: ([[104, 114, 0]], [[0, 500, 10]], 10, [0, 0, 0], [114, 304, 304])
            case .insertAtEnd: ([[100, 110, 0]], [[0, 500, 10]], 10, [0, 0, 0], [114, 304, 304])
            case .insertAtCoveredFrame: ([[100, 107, 0]], [[0, 500, 10]], 10, [0, 3, 0], [114, 304, 304])
            case .ownTrackOnly: ([[100, 108, 0]], [[0, 500, 8]], 8, [0, 0, 2], [110, 302, 300])
            case .otherTrackOnly: ([[100, 110, 0]], [[0, 500, 10]], 10, [0, 0, 0], [110, 298, 298])
            case .followTrack: ([[100, 107, 0]], [[0, 500, 10]], 10, [0, 2, 0], [108, 298, 298])
            case .trimOtherTrack: ([[100, 108, 0]], [[0, 502, 8]], 8, [0, 0, 2], [110, 300, 300])
            }
        }

        func apply(to session: inout Session) throws {
            let both: [TrackID] = ["t", "u"]
            if [.trimNeighbor, .deleteUnderNeighbor, .insertBesideCover, .insertAtCoveredFrame].contains(self) {
                try session.place(Clip(id: "Z", file: "g", start: 107, offset: 200, length: 3), on: "t")
            }
            switch self {
            case .trimEnd: try session.rippleTrim("A", edge: .end, by: -3, on: both, naming: [])
            case .trimStart: try session.rippleTrim("A", edge: .start, by: 3, on: both, naming: [])
            case .trimEndOut: try session.rippleTrim("A", edge: .end, by: 2, on: both, naming: [])
            case .trimStartOut: try session.rippleTrim("A", edge: .start, by: -2, on: both, naming: [])
            case .trimNeighbor: try session.rippleTrim("Z", edge: .start, by: 2, on: both, naming: [])
            case .deleteOverStart: try session.rippleDelete(97..<102, on: both, naming: [])
            case .deleteOverEnd: try session.rippleDelete(108..<113, on: both, naming: [])
            case .deleteInside: try session.rippleDelete(103..<105, on: both, naming: [])
            case .deleteTwoRanges: try session.rippleDelete([102..<104, 106..<107], on: both, naming: [])
            case .deleteUnderNeighbor: try session.rippleDelete(108..<109, on: both, naming: [])
            case .insertInside: try session.rippleInsert(4, at: 105, on: both, naming: [])
            case .insertBesideCover: try session.rippleInsert(4, at: 103, on: both, naming: [])
            case .insertAtStart: try session.rippleInsert(4, at: 100, on: both, naming: [])
            case .insertAtEnd: try session.rippleInsert(4, at: 110, on: both, naming: [])
            case .insertAtCoveredFrame: try session.rippleInsert(4, at: 108, on: both, naming: [])
            case .ownTrackOnly: try session.rippleDelete(108..<110, on: ["t"], naming: [])
            case .otherTrackOnly: try session.rippleDelete(103..<105, on: ["u"], naming: [])
            case .followTrack:
                // Only the silence at the end of the passage can go, because no clip of the track is cut.
                try session.trim("A", to: 100..<107)
                try session.setFollowTrack(true, tracks: ["t"])
                try session.rippleDelete(107..<109, on: both, naming: [])
            case .trimOtherTrack:
                try session.place(Clip(id: "V", file: "g", start: 90, offset: 100, length: 12), on: "u")
                try session.rippleTrim("V", edge: .end, by: -2, on: both, naming: [])
            }
        }
    }

    /// The fixed orders of the model with a ripple, and the ends of its rule. Controls: no ripple changes the
    /// passage, and an insert at an end or at a covered frame is inside.
    @Test(arguments: Edit.allCases) func aRippleEditKeepsTheOldReadingWhole(edit: Edit) throws {
        var session = try ReadingUseTests.session()
        try edit.apply(to: &session)
        let before = session
        let result = edit.result
        let reading = try Self.listed(session)
        #expect(Self.linked(session) == result.linked)
        #expect(Self.parts(reading) == result.parts)
        #expect(reading.length == result.length)

        let use = try session.useReading(1, of: "p")
        #expect([use.coveredAtStart, use.coveredAtEnd, use.moved] == result.use)
        let start = result.linked[0][0]
        #expect(
            ReadingUseTests.sound(ReadingUseTests.clips(session, linked: true))
                == (0..<(10 - use.coveredAtEnd.count)).map { "\(start.count + $0) h \(20 + $0)" }, "reading 1")
        let later = (["Y", "W"] as [ClipID]).compactMap { session.clip($0)?.clip.start }
        #expect(later == [result.later[0], result.later[1]])
        #expect(session.markers["m"]?.position == result.later[2])
        _ = try session.checkedData()

        try session.useReading(2, of: "p")
        #expect(session.tracks == before.tracks)
        #expect(session.markers == before.markers)
    }

    /// The edit removes a passage with no clip at its end. Control: the ripple measures it, and throws for a
    /// reading with no clip.
    @Test func aRippleDeleteOfAWholePassageIsOneUndoStep() throws {
        let before = try ReadingUseTests.session()
        var rippled = before
        try rippled.rippleDelete(95..<115, on: ["t", "u"], naming: [])
        #expect(rippled.passages == before.passages)

        var history = History(before)
        try history.edit { session throws(SessionError) in
            try session.rippleDelete(95..<115, on: ["t", "u"], naming: [])
        }
        #expect(history.session.passages.isEmpty)
        try history.undo()
        let isBack = history.session == before
        #expect(isBack, "one Undo")
    }

    /// The delete takes the last 2 frames of "p" and the first 2 frames of "q". Controls: only the first passage of a
    /// track changes, and only a passage of the first track.
    @Test(arguments: ["t", "u"] as [TrackID]) func aRippleDeleteChangesEachPassageThatItCuts(track: TrackID) throws {
        var session = try ReadingUseTests.session()
        try Self.addPassage(on: track, to: &session)
        try session.rippleDelete(108..<112, on: ["t", "u"], naming: [])
        #expect(Self.linked(session, "p") == [[100, 108, 0]])
        #expect(Self.linked(session, "q") == [[108, 116, 0]])
        let (first, second) = try (Self.listed(session, "p"), Self.listed(session, "q"))
        #expect(Self.parts(first) == [[0, 500, 8]])
        #expect(Self.parts(second) == [[0, 702, 8]])
        #expect([first.length, second.length] == [8, 8])
        _ = try session.checkedData()
    }

    /// A roll puts the first 2 frames of the passage "q" under "A". Control: the swap ripples the passages of its own
    /// track too.
    @Test func aSwapKeepsThePassageBesideIt() throws {
        var short = ReadingUseTests.old
        short.length = 6
        var session = try ReadingUseTests.session(old: [short], length: 6)
        try Self.addPassage(on: "t", to: &session)
        try session.roll("A", by: 2)
        let before = session

        try session.useReading(1, of: "p")
        #expect(Self.linked(session, "q") == [[106, 114, 2]])
        #expect(session.passages.last == before.passages.last)
        try session.useReading(2, of: "p")
        #expect(session.tracks == before.tracks)
        #expect(session.passages.last == before.passages.last)
    }

    /// A Replace is a ripple delete and a ripple insert. The pasted clip is no part of the passage, and a ripple
    /// beside it still changes the passage. Control: only the first of the two ripples counts.
    @Test func aReplaceInsideAPassageChangesItsLength() throws {
        var session = try ReadingUseTests.session()
        try session.replace(103..<105, with: session.excerpt(of: 300..<304, on: ["u"]), on: ["t"])
        #expect(Self.linked(session) == [[100, 103, 0], [107, 112, 7]])
        #expect(try Self.parts(Self.listed(session)) == [[0, 500, 3], [7, 505, 5]])
        #expect(try Self.listed(session).length == 12)

        try session.rippleDelete(101..<102, on: ["t", "u"], naming: [])
        #expect(Self.linked(session) == [[100, 101, 0], [101, 102, 1], [106, 111, 6]])
        #expect(try Self.listed(session).length == 11)
    }

    /// The rule `readingStays` of the model: after a ripple inside the visible range, a swap to reading 1 gives the
    /// sound of a swap with no ripple. Several ranges are one ripple each, from the last one to the first.
    @Test func aRippleInsideTakesNothingFromReading1AfterRandomEdits() throws {
        var random = SplitMix(seed: 103)
        let both: [TrackID] = ["t", "u"]
        var (swaps, covered, several) = (0, 0, 0)
        for step in 0..<1_000 {
            var session = try ReadingUseTests.session()
            for _ in 0..<Int.random(in: 0...4, using: &random) {
                ReadingUseTests.randomEdit(&session, using: &random)
            }
            var plain = session
            guard (try? plain.useReading(1, of: "p")) != nil, let range = session.passageRange("p", on: "t")?.visible
            else { continue }
            let (first, end) = (range.lowerBound.count, range.upperBound.count)
            if Bool.random(using: &random), first + 1 < end {
                let frame = Int.random(in: (first + 1)..<end, using: &random)
                let length = Int.random(in: 1...4, using: &random)
                try session.rippleInsert(Frames(length), at: Frames(frame), on: both, naming: [])
            } else {
                let ranges = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                    let start = Int.random(in: first..<end, using: &random)
                    return Frames(start)..<Frames(min(end, start + Int.random(in: 1...3, using: &random)))
                }
                var single = session
                for range in Session.merged(ranges).reversed() {
                    try single.rippleDelete(range, on: both, naming: [])
                }
                try session.rippleDelete(ranges, on: both, naming: [])
                guard !Self.linked(session).isEmpty else { continue }
                if Session.merged(ranges).count > 1 { several += 1 }
                let (one, other) = try (Self.listed(session), Self.listed(single))
                let isEqual =
                    Self.linked(session) == Self.linked(single) && Self.parts(one) == Self.parts(other)
                    && one.length == other.length
                try #require(isEqual, "case \(step): one ripple for each range")
            }
            let before = session
            let use = try session.useReading(1, of: "p")
            swaps += 1
            if use.coveredAtStart + use.coveredAtEnd > 0 { covered += 1 }
            let isWhole = zip(session.tracks, plain.tracks).allSatisfy {
                ReadingUseTests.sound($0.clips) == ReadingUseTests.sound($1.clips)
            }
            try #require(isWhole, "case \(step): reading 1")
            try session.useReading(2, of: "p")
            let isBack = session.tracks == before.tracks
            try #require(isBack, "case \(step): the swap back")
        }
        #expect(min(swaps, covered, several) >= 100, "\(swaps) swaps, \(covered) covered, \(several) with more ranges")
    }
}
