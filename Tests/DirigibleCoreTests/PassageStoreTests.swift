import Foundation
import Testing

@testable import DirigibleCore

/// What a take over a range stores in the list (decision 0090, C17). A wrong list loses the old audio of the user.
/// The session is that of `ReadingUseTests`: reading 2 of "p" plays at 100 to 110 on "t", between "X" and "Y".
struct PassageStoreTests {
    /// The session after a take of `length` frames over `range` on "t". Another length moves the later audio.
    static func take(_ before: Session, over range: Range<Frames>, length: Frames? = nil, file: FileID = "take") throws
        -> Session
    {
        var session = before
        let length = length ?? range.upperBound - range.lowerBound
        let move = range.lowerBound + length - range.upperBound
        try session.addFile(AudioFile(id: file, path: "\(file).wav", layout: .mono, length: 1_000))
        try session.changeLength(
            of: range, by: move, on: session.tracks.map(\.id), naming: ["t"],
            keeping: Set(session.passages.map(\.id)))
        try session.clear(range.lowerBound..<(range.lowerBound + length), on: ["t"])
        try session.place(
            Clip(id: ClipID(file.rawValue), file: file, start: range.lowerBound, offset: 0, length: length), on: "t")
        try session.storeReading(of: before, replaced: range, movedBy: move, on: "t", id: "new")
        return session
    }

    static func sound(_ session: Session) -> [[String]] { session.tracks.map { ReadingUseTests.sound($0.clips) } }

    /// Expects that a swap to an old reading gives the same sound before the take and after it.
    static func expectEachReading(
        of before: Session, in after: Session, lengths: [Frames]? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let passage = try #require(after.passages.first, sourceLocation: sourceLocation)
        #expect(after.passages.map(\.id) == ["p"], sourceLocation: sourceLocation)
        #expect(passage.readings.map(\.number) == Array(1...passage.playing), sourceLocation: sourceLocation)
        if let lengths {
            #expect(passage.readings.map(\.length) == lengths, sourceLocation: sourceLocation)
        }
        for number in 1..<passage.playing {
            var (old, new) = (before, after)
            try old.useReading(number, of: "p")
            try new.useReading(number, of: "p")
            #expect(sound(new) == sound(old), "reading \(number)", sourceLocation: sourceLocation)
        }
    }

    @Test(arguments: ReadingUseTests.Edit.allCases)
    func aTakeKeepsEachReadingAfterAnEdit(edit: ReadingUseTests.Edit) throws {
        var session = try ReadingUseTests.session()
        try edit.apply(to: &session)

        let after = try Self.take(session, over: 100..<110)

        try Self.expectEachReading(of: session, in: after)
    }

    struct Other: CustomTestStringConvertible {
        let range: Range<Frames>
        let length: Frames
        /// The length of each reading after the take. Reading 1 has 8 frames before it, and reading 2 has 10.
        let lengths: [Frames]
        var testDescription: String { "\(range) as \(length)" }
    }

    @Test(arguments: [
        Other(range: 95..<115, length: 20, lengths: [18, 20, 20]),
        Other(range: 103..<106, length: 3, lengths: [8, 10, 10]),
        Other(range: 108..<113, length: 5, lengths: [11, 13, 13]),
        Other(range: 103..<106, length: 7, lengths: [8, 10, 14]),
        Other(range: 95..<106, length: 2, lengths: [13, 15, 6]),
    ])
    func aTakeOverAnotherRangeExtendsEachReading(other: Other) throws {
        let session = try ReadingUseTests.session(
            old: [Clip(id: "old", file: "h", start: 0, offset: 20, length: 8)], length: 8)

        let after = try Self.take(session, over: other.range, length: other.length)

        try Self.expectEachReading(of: session, in: after, lengths: other.lengths)
    }

    /// The second take extends a stored reading that has parts of "X" and "Y" by other parts of them.
    @Test func aStoredReadingHasEachClipIDOneTime() throws {
        let first = try Self.take(ReadingUseTests.session(), over: 95..<115)

        let second = try Self.take(first, over: 90..<120, file: "take2")

        try Self.expectEachReading(of: first, in: second, lengths: [30, 30, 30, 30])
    }

    /// Case I of the model: the neighbor of a swap went, so 3 frames of reading 1 are only in the list.
    @Test func aTakeKeepsTheFramesThatASwapDidNotPlace() throws {
        var session = try ReadingUseTests.session()
        try session.place(Clip(id: "Z", file: "g", start: 100, offset: 200, length: 3), on: "t")
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        try #require(session.passages.first?.unplacedAtStart == 3)

        let passage = try #require(try Self.take(session, over: 108..<110).passages.first)

        let replaced = try #require(passage.readings.first(where: { $0.number == 1 }))
        #expect(ReadingUseTests.sound(replaced.clips) == ReadingUseTests.sound([ReadingUseTests.old]))
        #expect(passage.readings.map(\.number) == [1, 2, 3])
        #expect([passage.unplacedAtStart, passage.unplacedAtEnd] == [0, 0])
    }

    /// The neighbor covers all the audio of reading 1.
    @Test func aReadingWithNoUncoveredAudioStaysWhole() throws {
        let old = Clip(id: "old", file: "h", start: 7, offset: 27, length: 3)
        var session = try ReadingUseTests.session(old: [old])
        try session.place(Clip(id: "Z", file: "g", start: 107, offset: 200, length: 3), on: "t")

        let after = try Self.take(session, over: 100..<107)

        #expect(after.passages.first?.readings.map(\.length) == [10, 7, 7])
        #expect(after.passages.first?.readings.first?.clips == [old])
    }

    @Test func theLinkIsOnEachClipInTheRangeAndOnNoOther() throws {
        var session = try ReadingUseTests.session()
        let part = try session.split("A", at: 105)
        try session.move(part, to: "u", start: 200)

        let after = try Self.take(session, over: 95..<103)

        let linked = after.tracks[0].clips.filter { $0.link != nil }
        #expect(linked.map(\.range) == [95..<103, 103..<105])
        #expect(linked.map(\.link?.position) == [0, 8])
        #expect(after.clip(part)?.clip.link == nil)
    }

    /// Each take asks for the ID "new".
    @Test func aNewPassageGetsTheFirstFreeID() throws {
        var session = try ReadingUseTests.session()
        for (start, file) in [(60, "take"), (70, "take2"), (80, "take3")] as [(Frames, FileID)] {
            session = try Self.take(session, over: start..<(start + 5), file: file)
        }

        #expect(session.passages.map(\.id) == ["p", "new", "new-2", "new-3"])
        #expect(session.clip("take2")?.clip.link?.passage == "new-2")
    }

    @Test func aTakeOverSilenceStoresNothing() throws {
        var session = try ReadingUseTests.session()
        try session.clear(50..<200, on: ["t"])
        session = session.withoutEmptyPassages

        let after = try Self.take(session, over: 100..<110)

        #expect(after.passages.isEmpty)
        #expect(after.clip("take")?.clip.link == nil)
    }

    /// Both tracks are armed. The passage goes with the first one, and the second one gets its own.
    @Test func aPassageWithPartsOnTwoArmedTracksIsStoredOneTime() throws {
        var before = try ReadingUseTests.session()
        try before.move(before.split("A", at: 105), to: "u", start: 105)

        var after = before
        for (track, file) in [("t", "take"), ("u", "take2")] as [(TrackID, FileID)] {
            try after.addFile(AudioFile(id: file, path: "\(file).wav", layout: .mono, length: 1_000))
            try after.place(Clip(id: ClipID(file.rawValue), file: file, start: 100, offset: 0, length: 10), on: track)
        }
        try after.storeReading(of: before, replaced: 100..<110, movedBy: 0, on: "t", id: "new")
        try after.storeReading(of: before, replaced: 100..<110, movedBy: 0, on: "u", id: "new")

        #expect(after.passages.map(\.id) == ["p", "new"])
        #expect(after.passages.map { $0.readings.map(\.number) } == [[1, 2, 3], [1, 2]])
        #expect(after.clip("take")?.clip.link?.passage == "p")
        #expect(after.clip("take2")?.clip.link?.passage == "new")
    }
}
