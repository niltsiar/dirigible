import Testing

@testable import DirigibleCore

/// A take over more than one passage (decision 0090, C17). A wrong join loses the old readings of a sentence.
extension PassageStoreTests {
    /// The session of `ReadingUseTests` with two later passages on "t". Reading 2 of each one plays: "q" at 120 to 128
    /// with the readings 1 and 3, and "r" at 135 to 140 with reading 1. The list has the latest passage first.
    private static func passages() throws -> Session {
        var session = try ReadingUseTests.session()
        func add(_ id: PassageID, at start: Frames, _ new: Clip, old: [Int: Clip]) throws {
            var placed = new
            (placed.start, placed.link) = (start, PassageLink(passage: id, position: 0))
            try session.place(placed, on: "t")
            let readings = old.merging([2: new]) { $1 }.sorted { $0.key < $1.key }
            session.passages.insert(
                try Passage(
                    id: id, layout: .mono, playing: 2,
                    readings: readings.map { Reading(number: $0.key, length: $0.value.length, clips: [$0.value]) },
                    files: session.files), at: 0)
        }
        try add(
            "q", at: 120, Clip(id: "B", file: "f", start: 0, offset: 700, length: 8),
            old: [
                1: Clip(id: "q1", file: "h", start: 0, offset: 50, length: 6),
                3: Clip(id: "q3", file: "h", start: 0, offset: 70, length: 8),
            ])
        try add(
            "r", at: 135, Clip(id: "C", file: "f", start: 0, offset: 800, length: 5),
            old: [1: Clip(id: "r1", file: "h", start: 0, offset: 90, length: 5)])
        return session
    }

    /// The reading `number` of a passage before the take, which is the reading `joined` of "p" after it.
    typealias Stored = (passage: PassageID, number: Int, joined: Int)

    private static func expectSound(
        of stored: [Stored], in after: Session, as before: Session, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        for (passage, number, joined) in stored {
            var (old, new) = (before, after)
            try old.useReading(number, of: passage)
            try new.useReading(joined, of: "p")
            #expect(sound(new) == sound(old), "\(passage) \(number)", sourceLocation: sourceLocation)
        }
    }

    struct Join: CustomTestStringConvertible {
        let range: Range<Frames>
        let length: Frames
        /// Each reading of "p" after the take, in order, but not the one that plays.
        let stored: [Stored]
        let lengths: [Frames]
        let playing: Int
        /// The passages that the take does not join.
        let others: [PassageID]
        var testDescription: String { "\(range) as \(length)" }
    }

    private static let two: [Stored] = [("p", 1, 1), ("p", 2, 2), ("q", 1, 3), ("q", 3, 5)]

    /// The second and the third range have only a part of a passage. Reading 1 of "q" is 2 frames shorter than "q".
    @Test(arguments: [
        Join(range: 95..<130, length: 35, stored: two, lengths: [35, 35, 33, 35, 35], playing: 6, others: ["r"]),
        Join(range: 105..<125, length: 20, stored: two, lengths: [28, 28, 26, 28, 28], playing: 6, others: ["r"]),
        Join(range: 105..<125, length: 12, stored: two, lengths: [28, 28, 26, 28, 20], playing: 6, others: ["r"]),
        Join(
            range: 105..<136, length: 31, stored: two + [("r", 1, 6)], lengths: [40, 40, 38, 40, 40, 40], playing: 8,
            others: []),
    ])
    func aTakeJoinsThePassagesInItsRange(join: Join) throws {
        let session = try Self.passages()

        let after = try Self.take(session, over: join.range, length: join.length)

        let passage = try #require(after.passages.first { $0.id == "p" })
        #expect(passage.readings.map(\.number) == join.stored.map(\.joined) + [join.playing])
        #expect(passage.readings.map(\.length) == join.lengths)
        #expect(passage.playing == join.playing)
        #expect(after.passages.filter { $0.id != "p" } == session.passages.filter { join.others.contains($0.id) })
        try Self.expectSound(of: join.stored, in: after, as: session)
    }

    struct Runs: CustomTestStringConvertible {
        let range: Range<Frames>
        /// The start of a clip of 2 frames that covers an end of "p".
        var cover: Frames = 148
        /// The number and the length of each reading of "p" after the take.
        let readings: [Int: Frames]
        /// The passages that the take does not join.
        let others: [PassageID]
        /// The linked clips of "p" after the take.
        let linked: [Range<Frames>]
        let stored: [Stored]
        var testDescription: String { "\(range) with a cover at \(cover)" }
    }

    /// The last half of "p" is at 145 to 150, and a clip covers the first or the last 2 frames of "p". "q" and "r" are
    /// between the halves. A neighbor cuts an old reading only when the take joins the half that it covers.
    @Test(arguments: [
        Runs(
            range: 100..<103, readings: [1: 10, 2: 5, 3: 5], others: ["r", "q"], linked: [100..<103, 103..<105],
            stored: []),
        Runs(
            range: 103..<121, readings: [1: 33, 2: 28, 3: 26, 5: 28, 6: 28], others: ["r"],
            linked: [100..<103, 103..<121, 121..<128], stored: [("q", 1, 3), ("q", 3, 5)]),
        Runs(
            range: 146..<147, readings: [1: 8, 2: 3, 3: 3], others: ["r", "q"],
            linked: [145..<146, 146..<147, 147..<148], stored: []),
        Runs(
            range: 146..<147, cover: 100, readings: [1: 10, 2: 5, 3: 5], others: ["r", "q"],
            linked: [145..<146, 146..<147, 147..<150], stored: []),
        Runs(
            range: 103..<146, readings: [1: 8, 2: 48, 3: 46, 5: 48, 6: 48, 8: 48], others: [],
            linked: [100..<103, 103..<146, 146..<148], stored: [("q", 1, 3), ("q", 3, 5), ("r", 1, 6)]),
    ])
    func aTakeJoinsOnlyTheRunsThatItReaches(runs: Runs) throws {
        var session = try Self.passages()
        try session.move(session.split("A", at: 105), to: "t", start: 145)
        try session.place(Clip(id: "Z", file: "g", start: runs.cover, offset: 200, length: 2), on: "t")

        let after = try Self.take(session, over: runs.range)

        let passage = try #require(after.passages.first { $0.id == "p" })
        #expect(Dictionary(uniqueKeysWithValues: passage.readings.map { ($0.number, $0.length) }) == runs.readings)
        #expect(after.passages.filter { $0.id != "p" } == session.passages.filter { runs.others.contains($0.id) })
        #expect(after.tracks[0].clips.filter { $0.link?.passage == "p" }.map(\.range) == runs.linked)
        try Self.expectSound(of: runs.stored, in: after, as: session)
    }

    @Test func passagesThatOnlyTouchTheRangeStay() throws {
        let session = try Self.passages()

        let after = try Self.take(session, over: 110..<120)

        #expect(after.passages.dropLast() == session.passages[...])
        #expect(after.passages.last?.id == "new")
        #expect(after.clip("A")?.clip.link?.passage == "p")
        #expect(after.clip("B")?.clip.link?.passage == "q")
    }

    /// Frames 107 to 109 of "p" and 108 to 110 of "q" are only in the list, in one gap. So the take reaches "q" only
    /// through "p".
    @Test func eachUnplacedFrameOfOneGapIsInTheReadingOneTime() throws {
        var session = try Self.passages()
        try session.clear(110..<120, on: ["t"])
        for (cover, passage, number) in [(107, "p", 1), (120, "q", 3)] as [(Frames, PassageID, Int)] {
            try session.place(Clip(id: "Z", file: "g", start: cover, offset: 200, length: 3), on: "t")
            try session.useReading(number, of: passage)
            try session.removeClips(["Z"])
        }
        let second = try #require(session.tracks[0].clips.first { $0.link?.passage == "q" })
        try session.move(second.id, to: "t", start: 111)

        let after = try Self.take(session, over: 103..<104)

        let passage = try #require(after.passages.first { $0.id == "p" })
        #expect(passage.readings.map(\.number) == [1, 2, 3, 4, 6])
        let replaced = try #require(passage.readings.first)
        let sound = (0..<16).map { frame in "\(frame) h \(frame + (frame < 10 ? 20 : 62))" }
        #expect(ReadingUseTests.sound(replaced.clips) == sound)
    }
}
