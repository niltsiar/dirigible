import Foundation
import Testing

@testable import DirigibleCore

/// The refusals of a correction, each with a near input that passes (run correct-words, C5).
struct TranscriptCorrectRefusalTests {
    /// Words 1, 2, and 3 of the host are in the clips "A", "M", and "B", which play on in file "h". Word 4 is on the
    /// guest track. Transcript 2 has the word "other" between words 2 and 3.
    func session() throws -> Session {
        var session = try transcriptSession()
        for (index, id) in (["A", "M", "B"] as [ClipID]).enumerated() {
            let start = Frames(index * 30_000)
            try session.place(Clip(id: id, file: "h", start: start, offset: start, length: 30_000), on: "host")
        }
        try session.place(Clip(id: "G", file: "g", start: 0, offset: 0, length: 90_000), on: "guest")
        session.addWords(
            [(1, 10_000..<20_000, "one"), (2, 40_000..<50_000, "two"), (3, 70_000..<80_000, "three")], file: "h")
        session.addWords([(4, 10_000..<20_000, "yes")], file: "g")
        session.addWords([(1, 52_000..<58_000, "other")], file: "h", transcript: 2)
        return session
    }

    /// The refusal of the correction, which changes nothing. Nil when it passes.
    func refusal(_ session: Session, _ occurrences: [WordOccurrence], to text: String) throws -> SessionError? {
        var edited = session
        do throws(SessionError) {
            try edited.correctWords(occurrences, to: CorrectedText(text))
            return nil
        } catch {
            let same = edited == session
            #expect(same, "a refused correction changes nothing")
            return error
        }
    }

    @Test func theWordsAreNextToEachOther() throws {
        let session = try session()
        #expect(try refusal(session, session.occurrences([1, 3]), to: "a c") == .wordsNotTogether, "word 2 is in M")
        #expect(try refusal(session, session.occurrences([1, 2]), to: "a b") == nil)
        #expect(try refusal(session, session.occurrences([2, 3]), to: "b c") == nil, "a word of transcript 2 between")
        #expect(try refusal(session, [], to: "a") == .wordsNotTogether)
    }

    @Test func theWordsAreOfOneTrackAndOneTranscript() throws {
        let session = try session()
        let guest = session.occurrences([4], on: "guest")
        let other = session.occurrences([1], transcript: 2)
        #expect(try refusal(session, session.occurrences([1]) + guest, to: "a b") == .wordsNotTogether)
        #expect(try refusal(session, session.occurrences([2]) + other, to: "a b") == .wordsNotTogether)
        #expect(try refusal(session, guest, to: "no") == nil)
        #expect(try refusal(session, other, to: "no") == nil)
    }

    @Test func aCallHasAtMost500Words() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 600_000), on: "host")
        session.addWords((1...501).map { ($0, Frames($0 * 1_000)..<Frames($0 * 1_000 + 1_000), "a") }, file: "h")
        let all = session.occurrences(Array(1...501))
        let text = Array(repeating: "b", count: 501)
        #expect(try refusal(session, all, to: text.joined(separator: " ")) == .wordsNotTogether)
        #expect(try refusal(session, all.dropLast(), to: text.dropLast().joined(separator: " ")) == nil)
    }

    @Test func aWordThatIsNotThereNowIsRefused() throws {
        let session = try session()
        let word = try #require(session.occurrences([1]).first)
        let stale = WordOccurrence(word: word.word, fileStart: 9_999, clip: word.clip)
        let gone = WordOccurrence(word: word.word, fileStart: word.fileStart, clip: "X")
        #expect(try refusal(session, [stale], to: "a") == .unknownWord(stale))
        #expect(try refusal(session, [gone], to: "a") == .unknownWord(gone))
        #expect(try refusal(session, [word], to: "a") == nil)
    }

    @Test func aControlCharacterIsRefused() throws {
        let session = try session()
        #expect(try refusal(session, session.occurrences([1, 2]), to: "a\u{7} b") == .invalidText("a\u{7}"))
        var broken = session
        #expect(try broken.correct([1, 2], to: "a\r\nb\n").map(\.text) == ["a", "b"], "a line break is a space")
    }

    /// Clips "A" and "C" play the same audio, so the selection has word 1 two times.
    @Test func oneWordGetsOneText() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 30_000), on: "host")
        try session.place(Clip(id: "C", file: "h", start: 30_000, offset: 0, length: 30_000), on: "host")
        session.addWords([(1, 10_000..<20_000, "one")], file: "h")
        #expect(try refusal(session, session.occurrences([1]), to: "a b") == .correctionCrossesBorder)
        #expect(try refusal(session, session.occurrences([1]), to: "a a") == nil)
    }

    /// Words 1 and 2 are under two clips. A removal and an equal count move no time.
    @Test func anotherCountStaysInOneClip() throws {
        let session = try session()
        let words = session.occurrences([1, 2])
        #expect(try refusal(session, words, to: "a") == .correctionCrossesBorder)
        #expect(try refusal(session, words, to: "a b") == nil)
        #expect(try refusal(session, words, to: "") == nil)
    }

    /// The clips "A" and "C" play the same audio, so word 1 shows two times.
    @Test(arguments: ["two one", "one two", "one", "a b one"])
    func aWordOfTwoClipsHasOneText(typed: String) throws {
        var session = try transcriptSession()
        for (id, start) in [("A", 0), ("C", 30_000)] as [(ClipID, Frames)] {
            try session.place(Clip(id: id, file: "h", start: start, offset: 0, length: 30_000), on: "host")
        }
        session.addWords([(1, 10_000..<20_000, "one")], file: "h")
        let both = session.occurrences([1])
        try #require(both.count == 2)
        #expect(try refusal(session, both, to: typed) == .correctionCrossesBorder)
        #expect(try refusal(session, both, to: "two two") == nil)
        #expect(try refusal(session, both, to: "") == nil)
    }

    @Test func anotherCountStaysInOneCue() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 60_000), on: "host")
        session.addWords([(1, 0..<30_000, "Hello to you"), (2, 30_000..<60_000, "and to me")], file: "h")
        let cues = session.occurrences([1, 2])
        #expect(try refusal(session, cues, to: "Hello to youand to me") == .correctionCrossesBorder)
        #expect(try refusal(session, cues, to: "Hello to him or to me") == nil)
        #expect(try refusal(session, cues, to: "Hello to to me") == nil)
    }

    /// File "g" has word 2 of the host too, as at the edge of a clip that a split copied.
    @Test func anotherCountNeedsAllWordsInEachFile() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 60_000), on: "host")
        session.addWords([(1, 0..<20_000, "pod"), (2, 20_000..<40_000, "cast")], file: "h")
        session.addWords([(2, 0..<20_000, "cast")], file: "g")
        let words = session.occurrences([1, 2])
        #expect(try refusal(session, words, to: "podcast") == .correctionCrossesBorder)
        #expect(try refusal(session, words, to: "pots cast") == nil)
        #expect(try refusal(session, session.occurrences([1]), to: "a pod") == nil)
    }

    /// A word of `length` frames with the number `number` gets `count` new words. Each one needs a number too.
    @Test(arguments: [
        (2, 1, 2, true), (2, 1, 3, false), (9_000, 1, 500, true), (9_000, 1, 501, false), (9_000, Int.max - 3, 2, true),
        (9_000, Int.max - 2, 2, false),
    ])
    func eachNewWordNeedsAFrame(length: Int, number: Int, count: Int, fits: Bool) throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 60_000), on: "host")
        session.addWords([(number, 0..<Frames(length), "one")], file: "h")
        let text = Array(repeating: "a", count: count).joined(separator: " ")
        #expect(try refusal(session, session.occurrences([number]), to: text) == (fits ? nil : .noRoomForWords))
    }
}
