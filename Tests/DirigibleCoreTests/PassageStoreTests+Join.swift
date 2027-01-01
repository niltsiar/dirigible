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

    /// The take is only over the first part of "p". A swap of "p" is not possible before the take, because "q" and "r"
    /// are between its parts.
    @Test func aPassageBetweenTwoPartsOfAnotherOneJoins() throws {
        var session = try Self.passages()
        try session.move(session.split("A", at: 105), to: "t", start: 145)

        let after = try Self.take(session, over: 100..<103)

        #expect(after.passages.map(\.id) == ["p"])
        #expect(after.passages.first?.readings.map(\.number) == [1, 2, 3, 5, 6, 8])
        #expect(after.passages.first?.readings.map(\.length) == [10, 50, 48, 50, 50, 50])
        try Self.expectSound(of: [("q", 1, 3), ("q", 3, 5), ("r", 1, 6)], in: after, as: session)
    }

    @Test func passagesThatOnlyTouchTheRangeStay() throws {
        let session = try Self.passages()

        let after = try Self.take(session, over: 110..<120)

        #expect(after.passages.dropLast() == session.passages[...])
        #expect(after.passages.last?.id == "new")
        #expect(after.clip("A")?.clip.link?.passage == "p")
        #expect(after.clip("B")?.clip.link?.passage == "q")
    }

    /// Frames 107 to 109 of "p" and 108 to 110 of "q" are only in the list, in one gap.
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

        let after = try Self.take(session, over: 109..<110)

        let passage = try #require(after.passages.first { $0.id == "p" })
        #expect(passage.readings.map(\.number) == [1, 2, 3, 4, 6])
        let replaced = try #require(passage.readings.first)
        let sound = (0..<16).map { frame in "\(frame) h \(frame + (frame < 10 ? 20 : 62))" }
        #expect(ReadingUseTests.sound(replaced.clips) == sound)
    }
}
