import Foundation
import Testing

@testable import DirigibleCore

/// The file text of a transcript (decision 0061, criterion C11 of run 2026-10-22-take-sync).
struct SubtitlesTests {
    /// C11. A subtitle with no length is left out and counted, a word with no length stays in a subtitle
    /// of several words, and the transcript choice is checked.
    @Test func theTranscriptChoiceAndTheEmptyRange() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords([(1, 10_000..<20_000, "one"), (2, 30_000..<30_000, "none")], file: "h")
        session.addWords([(1, 50_000..<60_000, "other")], file: "h", transcript: 2)

        func file(_ transcript: Int?, eachWord: Bool = true, of session: Session) throws -> (text: String, left: Int) {
            try session.transcriptFile(ofTranscript: transcript, as: .subtitles(.srt, eachWord: eachWord))
        }

        #expect(throws: SubtitleError.severalTranscripts([1, 2])) { try file(nil, of: session) }
        #expect(throws: SubtitleError.unknownTranscript(3)) { try file(3, of: session) }
        let (words, joined) = (try file(1, of: session), try file(1, eachWord: false, of: session))
        #expect(words.text == "1\n00:00:00,208 --> 00:00:00,417\none\n" && words.left == 1)
        #expect(joined.text == "1\n00:00:00,208 --> 00:00:00,625\none none\n" && joined.left == 0)
        #expect(try file(2, of: session).text == "1\n00:00:01,042 --> 00:00:01,250\nother\n")
        session.addWords([(1, 5_000..<5_000, "z")], file: "h", transcript: 3)
        #expect(throws: SubtitleError.noCue) { try file(3, of: session) }
        #expect(throws: SubtitleError.noTranscript) { try file(nil, of: Session(sampleRate: 48_000)) }
        #expect(throws: SubtitleError.unknownTranscript(1)) { try file(1, of: Session(sampleRate: 48_000)) }
    }
}
