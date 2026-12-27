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
        ]
        let words = WhisperWords.join(tokens)

        #expect(words.map(\.text) == ["Hola", "qué", "tal", "sí", "no"])
        #expect(words.allSatisfy { $0.text.unicodeScalars.allSatisfy(\.isStorableInSession) })
        #expect(words.first { $0.text == "tal" } == TimedWord(text: "tal", start: 35, end: 50))
    }
}
