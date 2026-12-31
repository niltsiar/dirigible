import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The search of the transcript pane (run correct-words, criterion C12).
struct TranscriptSearchTests {
    typealias Voice = TranscriptTextTests.Voice

    /// The search of one track "Host" whose words are `words`, one each 0.5 s, so they are one paragraph.
    static func search(_ words: [String]) throws -> TranscriptSearch {
        let units = words.enumerated().map { ($0.offset * 24_000, ($0.offset + 1) * 24_000, $0.element) }
        return TranscriptSearch(
            TranscriptText(session: try TranscriptTextTests.session([try Voice("host", "Host", units)])))
    }

    /// The case, the accents, and the marks at the word edges do not count. A word with the query two times is one
    /// match.
    @Test func aPartOfAWordFindsTheWholeWord() throws {
        let search = try Self.search(["Café,", "con", "leche"])

        #expect(search.matches("cafe con") == [0..<2])
        #expect(search.matches("FÉ CON LE") == [0..<3])
        #expect(search.matches("«leche»") == [2..<3])
        #expect(search.matches("e") == [0..<1, 2..<3])
    }

    /// A unit that is only a mark has no word, so a match goes over it.
    @Test func severalWordsMatchOverAMark() throws {
        let search = try Self.search(["so", "-", "so", "so"])

        #expect(search.matches("so so") == [0..<3])
    }

    /// So the step from a match to the first one after it goes to each match of the count.
    @Test(arguments: ["no no", "o n"]) func aWordIsInOneMatchOnly(query: String) throws {
        let search = try Self.search(["no", "no", "no", "no", "no"])

        #expect(search.matches(query) == [0..<2, 2..<4])
    }

    @Test func aHeaderDoesNotMatch() throws {
        let search = try Self.search(["one", "two"])

        #expect(search.matches("Host") == [])
        #expect(search.matches("0:00") == [])
    }

    /// A pause of 2 s starts a second paragraph.
    @Test func aMatchStaysInOneParagraph() throws {
        let voice = try Voice("host", "Host", [(0, 24_000, "one"), (120_000, 144_000, "two")])
        let search = TranscriptSearch(TranscriptText(session: try TranscriptTextTests.session([voice])))

        #expect(search.matches("one two") == [])
        #expect(search.matches("two") == [1..<2])
    }

    /// A long speech shows as two paragraphs, and a match goes over their border.
    @Test func aMatchCrossesAPiece() throws {
        var units = TranscriptTextTests.speech(80, sentence: 10)
        (units[69].2, units[70].2) = ("omegazzz.", "alphazzzz")
        let text = TranscriptText(session: try TranscriptTextTests.session([try Voice("host", "Host", units)]))
        try #require(text.headers.count == 2 && text.lines[69] != text.lines[70])

        #expect(TranscriptSearch(text).matches("omegazzz alphazzzz") == [69..<71])
    }

    @Test(arguments: ["", "  ", "...", "¿ ?"])
    func aQueryWithNoWordMatchesNothing(query: String) throws {
        #expect(try Self.search(["one", "¿qué?"]).matches(query) == [])
    }

    /// The fold of "ß" and of "İ" has another length than the word, and the words after them still match.
    @Test func aFoldOfAnotherLengthKeepsThePlaces() throws {
        let search = try Self.search(["Straße", "İzmir", "café"])

        #expect(search.matches("strasse") == [0..<1])
        #expect(search.matches("izmir") == [1..<2])
        #expect(search.matches("zmir cafe") == [1..<3])
    }
}
