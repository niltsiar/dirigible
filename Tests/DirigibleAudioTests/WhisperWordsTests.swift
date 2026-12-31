import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

struct WhisperWordsTests {
    /// The tokens of a real run of the base model with VAD on the Spanish C14 fixture (S0 probe):
    /// 100 tokens, 6 of them special, with times in steps of 10 ms.
    struct Fixture: Decodable {
        struct Token: Decodable {
            let bytes: [UInt8]
            let t0: Int
            let t1: Int
        }
        let text: String
        let tokens: [Token]

        static func load() throws -> Fixture {
            let url = URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "Fixtures/whisper-tokens.json")
            return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        }
    }

    @Test func aCharacterSplitOverTwoTokensJoins() {
        let bytes = Array(" mañana".utf8)
        let cut = bytes.firstIndex(of: 0xC3)! + 1
        let tokens = [
            WhisperToken(bytes: Array(bytes[..<cut]), start: 100, end: 120, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array(bytes[cut...]), start: 120, end: 150, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array(" sale".utf8), start: 160, end: 190, isSpecial: false, segment: 0),
        ]
        #expect(
            WhisperWords.join(tokens) == [
                TimedWord(text: "mañana", start: 100, end: 150), TimedWord(text: "sale", start: 160, end: 190),
            ])
    }

    /// Gate 1 item 1. A control character or U+FFFF inside a word breaks the word, so each text
    /// passes the session text rule. A greedy run can repeat such a token in each run of a track.
    @Test func aControlCharacterInsideAWordBreaksTheWord() {
        let tokens = [
            WhisperToken(bytes: Array(" Hola\nqué".utf8), start: 10, end: 30, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array("\t".utf8), start: 30, end: 35, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array("tal".utf8), start: 35, end: 50, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array(" sí\u{FFFF}no".utf8), start: 60, end: 80, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array(" ya\u{FFFF}?".utf8), start: 80, end: 90, isSpecial: false, segment: 0),
        ]
        let words = WhisperWords.join(tokens)

        #expect(words.map(\.text) == ["Hola", "qué", "tal", "sí", "no", "ya ?"])
        #expect(words.allSatisfy { $0.text.unicodeScalars.allSatisfy(\.isStorableInSession) })
        #expect(words.first { $0.text == "tal" } == TimedWord(text: "tal", start: 35, end: 50))
    }

    static func token(_ text: String, _ start: Int, _ end: Int, segment: Int = 0) -> WhisperToken {
        WhisperToken(bytes: Array(text.utf8), start: start, end: end, isSpecial: false, segment: segment)
    }

    /// The tokens of the base model for a French voice of `say`. The times are test values.
    @Test func aMarkWithASpaceStaysWithTheWordBeforeIt() {
        let texts = [
            " Tu", " as", " vu", " le", " match", " hier", " soir", " ?", " Non", ",", " pourquoi", " ?", " C", "'",
            "était", " inc", "royable", " !", " Quel", " match", " ?",
        ]
        let words = WhisperWords.join(texts.enumerated().map { Self.token($1, $0 * 20, $0 * 20 + 20) })

        #expect(
            words.map(\.text) == [
                "Tu", "as", "vu", "le", "match", "hier", "soir ?", "Non,", "pourquoi ?", "C'était", "incroyable !",
                "Quel", "match ?",
            ])
    }

    @Test(arguments: [" ?", " !", " :", " ;", " %", " &", " ?!", " ?\"", " %.", " %,", " ?)", " ?...", " :)"])
    func eachMarkStays(mark: String) {
        let words = WhisperWords.join([
            Self.token(" soir", 100, 130), Self.token(mark, 900, 950), Self.token(" Non", 960, 990),
        ])
        #expect(
            words == [
                TimedWord(text: "soir\(mark)", start: 100, end: 130), TimedWord(text: "Non", start: 960, end: 990),
            ])
    }

    /// The word ends at 1.5 s, and its mark comes after a pause of about 6 s.
    @Test func aCutBeforeAPauseTakesOnlyTheJoinedWord() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("host", name: "host", layout: .mono)
        try session.addFile(AudioFile(id: "h", path: "h.wav", layout: .mono, length: 480_000))
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 480_000), on: "host")
        let words = WhisperWords.join([
            Self.token(" so", 50, 100), Self.token(" pod", 100, 130), Self.token("cast", 130, 150),
            Self.token(" ?", 740, 750), Self.token(" go", 750, 800),
        ])
        let map = SpanMap(clips: try #require(session.track("host")).clips, session: session)
        try session.addTranscript(map.fileWords([words], in: [0..<map.length]).words, name: "t", derived: [])

        let word = try #require(session.words().first { $0.text == "podcast ?" })
        #expect(try session.cutWords([word.occurrence]) == [48_000..<72_000])
    }

    /// A second decode can replace the words of segment 1, and it does not know the word before them.
    @Test func aMarkOfALaterSegmentDrops() {
        let words = WhisperWords.joinWithSegments([
            Self.token(" bon", 100, 130), Self.token(" ?", 900, 950, segment: 1),
            Self.token(" Je", 960, 990, segment: 1),
        ])
        #expect(words.map(\.word.text) == ["bon", "Je"])
        #expect(words.map(\.segment) == [0, 1])
    }

    @Test func aRepeatedMarkStaysOnce() {
        let marks = [" ?", " ?", " ?", " !"].map { Self.token($0, 130, 150) }
        #expect(WhisperWords.join([Self.token(" soir", 100, 130)] + marks).map(\.text) == ["soir ? !"])
    }

    @Test func noiseDrops() {
        for noise in [" -", " ♪", " [", " (", " >>", " «", " $", " ..."] {
            let words = WhisperWords.join([Self.token(" soir", 100, 130), Self.token(noise, 130, 150)])
            #expect(words == [TimedWord(text: "soir", start: 100, end: 130)], "\(noise)")
        }
        #expect(WhisperWords.join([Self.token(" ?", 0, 20), Self.token(" Non", 20, 40)]).map(\.text) == ["Non"])
    }
}
