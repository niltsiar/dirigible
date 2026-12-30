import Foundation
import Testing

@testable import DirigibleCore

/// The correction of transcript words with another count of words (decision 0055, Correction; run correct-words, C2 to
/// C4 and C6).
struct TranscriptCorrectCountTests {
    /// Clip "H" over file "h", with `words` in transcript 1.
    func session(_ words: [(Int, Range<Frames>, String)], window: Range<Frames> = 0..<200_000) throws -> Session {
        var session = try transcriptSession()
        let clip = Clip(
            id: "H", file: "h", start: 0, offset: window.lowerBound, length: window.upperBound - window.lowerBound)
        try session.place(clip, on: "host")
        session.addWords(words, file: "h")
        return session
    }

    @Test func twoWordsBecomeOneWithTheirWholeTime() throws {
        var session = try session([
            (1, 0..<10_000, "the"), (2, 10_000..<20_000, "pod"), (3, 22_000..<40_000, "cast"),
            (4, 50_000..<60_000, "is"),
        ])
        let words = try session.correct([1, 2, 3, 4], to: "the podcast is")

        #expect(words == session.words() && words.map(\.text) == ["the", "podcast", "is"])
        #expect(session.anchorRows("h") == ["1 0 10000 the", "5 10000 40000 podcast", "4 50000 60000 is"])
    }

    @Test func oneWordBecomesTwoInsideItsTime() throws {
        var session = try session([(1, 0..<40_000, "alot"), (2, 40_000..<50_000, "of")])
        let words = try session.correct([1], to: "a lot")

        #expect(words.map(\.text) == ["a", "lot"])
        #expect(session.anchorRows("h") == ["3 0 10000 a", "4 10000 40000 lot", "2 40000 50000 of"])
    }

    /// C2. The word "store" starts later after "the", so its old occurrence is refused. A word after another word of
    /// the call takes the time of the word before it.
    @Test func anAddedWordNeverTakesTheOccurrenceOfItsNeighbour() throws {
        let before = try session([(1, 0..<10_000, "went"), (2, 10_000..<30_000, "store")])
        let store = before.occurrences([2])

        var first = before
        try first.correct([2], to: "the store")
        #expect(first.anchorRows("h") == ["1 0 10000 went", "3 10000 17500 the", "2 17500 30000 store"])
        #expect(throws: SessionError.unknownWord(store[0])) { try first.correctWords(store, to: CorrectedText("shop")) }

        var second = before
        try second.correct([1, 2], to: "went the store")
        #expect(second.anchorRows("h") == ["1 0 5714 went", "3 5714 10000 the", "2 10000 30000 store"])
        #expect(second.occurrences([2]) == store)
    }

    @Test func anEmptyTextRemovesTheWordsAndKeepsTheAudio() throws {
        var session = try session([(1, 0..<10_000, "bye"), (2, 90_000..<95_000, "Thanks"), (3, 95_000..<99_000, "all")])
        let tracks = session.tracks

        #expect(try session.correct([2, 3], to: " \n").isEmpty)
        #expect(session.anchorRows("h") == ["1 0 10000 bye"])
        #expect(try session.correct([1], to: "").isEmpty)
        #expect(session.transcripts.isEmpty, "the last word takes the transcript with it")
        #expect(session.tracks == tracks)
    }

    /// C4. In a transcript of words, the same change of "Yes." gives two words.
    @Test func aCueStaysOneUnit() throws {
        var cues = try session([(1, 0..<30_000, "Hello to you."), (2, 30_000..<40_000, "Yes.")])
        try cues.correct([1], to: "Hello to all  of you.")
        try cues.correct([2], to: "Oh yes.")
        #expect(cues.anchorRows("h") == ["1 0 30000 Hello to all of you.", "2 30000 40000 Oh yes."])
        try cues.correct([1, 2], to: "Hello you. Oh yes.")
        #expect(cues.anchorRows("h") == ["1 0 30000 Hello you.", "2 30000 40000 Oh yes."])

        var words = try session([(1, 0..<10_000, "so"), (2, 10_000..<20_000, "we"), (3, 30_000..<36_000, "Yes.")])
        try words.correct([3], to: "Oh yes.")
        #expect(
            words.anchorRows("h") == ["1 0 10000 so", "2 10000 20000 we", "4 30000 32000 Oh", "5 32000 36000 yes."])
    }

    @Test(arguments: [
        ("We like podcasts a lot.", "We like potcasts a lot."), ("We like pod casts a lot.", "We like potcasts a lot."),
    ]) func oneWrongWordInTwoCuesChangesOneCue(right: String, wrong: String) throws {
        var session = try session([(1, 0..<30_000, wrong), (2, 30_000..<60_000, "They are fun to make.")])
        try session.correct([1, 2], to: right + " They are fun to make.")
        #expect(session.anchorRows("h") == ["1 0 30000 \(right)", "2 30000 60000 They are fun to make."])
    }

    /// C6. The clip plays only the last 60 000 or the first 60 000 of the 100 000 frames of the word.
    @Test(
        arguments: [
            (40_000..<100_000, ["2 40000 55000 a", "3 55000 100000 lot"]),
            (0..<60_000, ["2 0 15000 a", "3 15000 60000 lot"]),
        ] as [(Range<Frames>, [String])])
    func aHalfShownWordShowsBothNewWords(window: Range<Frames>, rows: [String]) throws {
        var session = try session([(1, 0..<100_000, "alot")], window: window)
        #expect(try session.correct([1], to: "a lot").map(\.text) == ["a", "lot"])
        #expect(session.anchorRows("h") == rows)
    }

    /// C6. The clip "T" plays 30 000 frames in the middle of the word.
    @Test func aTeaserClipShowsBothNewWords() throws {
        var session = try session([(1, 0..<100_000, "alot")])
        try session.place(Clip(id: "T", file: "h", start: 0, offset: 30_000, length: 30_000), on: "guest")
        try session.correct([1], to: "a lot")
        #expect(session.numbers(under: "H") == [2, 3] && session.numbers(under: "T") == [2, 3])
    }
}
