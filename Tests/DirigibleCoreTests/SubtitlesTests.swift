import Foundation
import Testing

@testable import DirigibleCore

/// The cues of a transcript and the SRT and WebVTT text (decision 0061, criterion C11 of run
/// 2026-10-22-take-sync).
struct SubtitlesTests {
    /// C11. A word with no length is left out and counted, and the transcript choice is checked.
    @Test func theTranscriptChoiceAndTheEmptyRange() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords([(1, 10_000..<20_000, "one"), (2, 30_000..<30_000, "none")], file: "h")
        session.addWords([(1, 50_000..<60_000, "other")], file: "h", transcript: 2)

        #expect(throws: SubtitleError.severalTranscripts([1, 2])) { try session.cues(ofTranscript: nil) }
        #expect(throws: SubtitleError.unknownTranscript(3)) { try session.cues(ofTranscript: 3) }
        let (cues, left) = try session.cues(ofTranscript: 1)
        #expect(cues.map(\.text) == ["one"] && left == 1)
        #expect(try session.cues(ofTranscript: 2).cues.map(\.text) == ["other"])
        session.addWords([(1, 5_000..<5_000, "z")], file: "h", transcript: 3)
        #expect(throws: SubtitleError.noCue) { try session.cues(ofTranscript: 3) }
        #expect(throws: SubtitleError.noTranscript) { try Session(sampleRate: 48_000).cues(ofTranscript: nil) }
        #expect(throws: SubtitleError.unknownTranscript(1)) { try Session(sampleRate: 48_000).cues(ofTranscript: 1) }
    }
}
