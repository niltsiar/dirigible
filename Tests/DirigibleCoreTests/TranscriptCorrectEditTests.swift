import Foundation
import Testing

@testable import DirigibleCore

/// A corrected word and the other edits (run correct-words, C8).
struct TranscriptCorrectEditTests {
    /// Clip "H" with the words "the", "potcast", and "is".
    func session() throws -> Session {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords(
            [(1, 10_000..<20_000, "the"), (2, 20_000..<30_000, "potcast"), (3, 60_000..<70_000, "is")], file: "h")
        return session
    }

    @Test func oneUndoBringsTheOldWordsBack() throws {
        var history = History(try session())
        try history.edit { (session: inout Session) throws in try session.correct([1, 2], to: "a podcast") }

        try history.undo()
        #expect(history.session.words().map(\.text) == ["the", "potcast", "is"] && !history.canUndo)
        try history.redo()
        #expect(history.session.words().map(\.text) == ["a", "podcast", "is"])
    }

    @Test func theTextStaysThroughASplitATrimAndAPaste() throws {
        var session = try session()
        try session.correct([2], to: "podcast")
        try session.split("H", at: 50_000)
        try session.trim("H", to: 16_000..<50_000)
        #expect(session.words().map(\.text) == ["podcast", "is"])

        var target = Session(sampleRate: 48_000)
        try target.addTrack("t", name: "T", layout: .mono)
        let record = AudioFile(id: "h2", path: "h2.wav", layout: .mono, length: 1_000_000)
        try target.addFile(record)
        try target.paste(try session.excerpt(of: ["H"]).mapped(to: ["h": record]), at: 0, on: ["t"])
        #expect(target.words().map(\.text) == ["podcast"])
    }

    @Test func aTranscriptionReplacesACorrectedWord() throws {
        var history = History(try session())
        try history.edit { (session: inout Session) throws in try session.correct([2], to: "podcast") }
        let word = try #require(FileWords.Word(file: "h", range: 20_000..<30_000, text: "broadcast"))
        try history.edit { (session: inout Session) throws in
            try session.addTranscript(FileWords([word], read: ["h": [0..<50_000]]), name: "new", derived: [])
        }
        #expect(history.session.words().map(\.text) == ["broadcast", "is"])
        try history.undo()
        #expect(history.session.words().map(\.text) == ["the", "podcast", "is"])
    }
}
