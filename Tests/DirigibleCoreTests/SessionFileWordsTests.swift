import Foundation
import Testing

@testable import DirigibleCore

/// The words of a transcription job in file frames (decision 0065 D4; run whisper-in-app, criteria
/// C21 and C25).
struct SessionFileWordsTests {
    func words(_ list: [(FileID, Range<Frames>, String)]) throws -> FileWords {
        FileWords(try list.map { try #require(FileWords.Word(file: $0.0, range: $0.1, text: $0.2)) })
    }

    /// Decision 0057 D11. A word of a rendered file goes to the root, in root frames, and shows
    /// under a clip of the rendered file. A derived entry of a rendered file copies nothing: the
    /// root holds its words.
    @Test func wordsOfARenderedFileAnchorToItsRoot() throws {
        var session = try transcriptSession()
        let origin = RenderOrigin(
            source: "h", offset: 100_000, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: 50_000, origin: origin))
        try session.place(Clip(id: "R", file: "r", start: 0, offset: 0, length: 50_000), on: "host")
        let report = try session.addTranscript(
            try words([("r", 1_000..<2_000, "hola")]), name: "t", derived: [("h", "r", 100_000..<150_000)])

        let id = try #require(report.id)
        #expect(
            session.transcripts[id]?.words?["h"]?.all == [Anchor(number: 1, range: 101_000..<102_000, text: "hola")])
        #expect(session.transcripts[id]?.words?["r"] == nil)
        #expect(session.words().map(\.range) == [1_000..<2_000])
    }

    /// The old word has its midpoint before the new word and holds the midpoint of it, in the file and in its
    /// derived file.
    @Test func aLongOldWordGoesFromADerivedFileToo() throws {
        var session = try transcriptSession()
        try session.addFile(AudioFile(id: "d", path: "d.wav", layout: .mono, length: 1_000_000))
        for file in ["h", "d"] as [FileID] { session.addWords([(1, 0..<300_000, "old")], file: file) }
        let report = try session.addTranscript(
            try words([("h", 290_000..<300_000, "new")]), name: "t", derived: [("h", "d", 0..<1_000_000)])

        let id = try #require(report.id)
        #expect(session.transcripts.count == 1)
        #expect(session.transcripts[id]?.words?["d"]?.all.map(\.text) == ["new"])
    }
}
