import Foundation
import Testing

@testable import DirigibleCore

/// A package XML file from another person (decision 0003): the reader refuses deep nesting, each
/// file on which the parser pass stops, and an origin past its source, and it keeps opening each
/// valid prolog.
extension SessionFileTests {
    static let declaration = #"<?xml version="1.0" encoding="UTF-8"?>"#
    static let sessionRoot =
        #"<session xmlns="https://github.com/niltsiar/dirigible/session" version="1" sampleRate="48000">"#

    /// The writer output of `session` with its XML declaration replaced by `prolog`.
    static func written(_ session: Session, prolog: String) throws -> Data {
        let text = String(decoding: try session.checkedData(), as: UTF8.self)
        try #require(text.hasPrefix(declaration), "the writer declaration comes first")
        return Data(text.replacing(declaration, with: prolog, maxReplacements: 1).utf8)
    }

    /// An empty session root with `depth - 1` closed unknown elements nested in it.
    static func nested(depth: Int) -> Data {
        let inner = depth - 1
        let text =
            declaration + "\n" + sessionRoot + String(repeating: "<a>", count: inner)
            + String(repeating: "</a>", count: inner) + "</session>\n"
        return Data(text.utf8)
    }

    /// C4, X8 and X9: depth 64 (the root counted as 1) opens equal to the file with no nesting;
    /// depth 65 is refused.
    @Test func depthSixtyFourOpensAndSixtyFiveIsRefused() throws {
        let flat = try Session(xml: Self.nested(depth: 1))

        #expect(try Session(xml: Self.nested(depth: 64)) == flat, "depth 64 opens")
        #expect(throws: SessionFileError.malformedXML, "depth 65") { try Session(xml: Self.nested(depth: 65)) }
    }

    /// C6, X10 to X12: the origin of "a NR" (300,000 frames) in "z" (1,000,000 frames) with the
    /// offset `Int.max`, 700,000 (the last range inside the source), and 700,001.
    @Test func anOriginOffsetPastTheSourceIsRefused() throws {
        let session = try renderedBeforeSource()
        let text = String(decoding: try session.checkedData(), as: UTF8.self)
        try #require(text.contains(#"offset="200000""#))
        func read(_ offset: String) throws(SessionFileError) -> Session {
            try Session(xml: Data(text.replacing(#"offset="200000""#, with: #"offset="\#(offset)""#).utf8))
        }

        #expect(throws: SessionFileError.invalidSession(.invalidOrigin("a NR")), "X10") {
            try read("9223372036854775807")
        }
        #expect(try read("700000").files["a NR"]?.origin?.offset == 700_000, "X11")
        #expect(throws: SessionFileError.invalidSession(.invalidOrigin("a NR")), "X12") { try read("700001") }
    }

    /// C7, fuzz seed 20261104 case 112 (M10): a word text with a CR, as `&#13;`, is refused, because
    /// the writer cannot write it back. A word with other text decodes equal.
    @Test func aWordWithAControlCharacterIsRefused() throws {
        let words: [FileID: Anchors] = ["h": Anchors([Anchor(number: 1, range: 0..<10, text: "Café 🎙️")])]
        let text = String(decoding: TranscriptStore.encode(words), as: UTF8.self)
        try #require(text.contains("1 0 10 Café 🎙️"))
        #expect(try TranscriptStore.decode(Data(text.utf8)) == words)

        let carriageReturn = Data(text.replacing("Café 🎙️", with: "a&#13;b").utf8)
        #expect(throws: SessionFileError.invalidValue(element: "words", attribute: "line")) {
            try TranscriptStore.decode(carriageReturn)
        }
    }

    /// C4, X23: 11 MB of episode notes and an 11 MB `<words>` text node open, equal.
    @Test func elevenMegabyteTextNodesOpen() throws {
        var session = Session(sampleRate: 48_000)
        var episode = Episode()
        episode.notes = EpisodeNotes(String(repeating: "n", count: 11_000_000))
        session.setEpisode(episode)
        let data = try session.checkedData()
        #expect(data.count > 11_000_000)
        #expect(try Session(xml: data) == session, "the notes")

        let words: [FileID: Anchors] = [
            "h": Anchors([
                Anchor(number: 1, range: 0..<10, text: String(repeating: "w", count: 11_000_000)),
                Anchor(number: 2, range: 20..<30, text: "end"),
            ])
        ]
        let encoded = TranscriptStore.encode(words)
        #expect(encoded.count > 11_000_000)
        #expect(try TranscriptStore.decode(encoded) == words, "the words")
    }
}
