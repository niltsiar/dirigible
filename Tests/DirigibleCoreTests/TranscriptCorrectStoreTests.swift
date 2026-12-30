import Foundation
import Testing

@testable import DirigibleCore

/// A corrected transcript in the package (run correct-words, C7).
struct TranscriptCorrectStoreTests {
    let package = TestTemp.root.appending(path: "TranscriptCorrect-\(UUID())/E.dirigible")

    /// The bytes of each file in `Transcripts/`, by name.
    func files() throws -> [String: Data] {
        let folder = package.appending(path: "Transcripts")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return try Dictionary(
            uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: folder.appending(path: $0))) })
    }

    /// Clip "H" with the words "the" and "potcast", and a dash that is a word of its own. The last text has two spaces.
    func session() throws -> Session {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords(
            [(1, 10_000..<20_000, "the"), (2, 20_000..<30_000, "-"), (3, 30_000..<40_000, "potcast  !")], file: "h")
        return session
    }

    /// C7. The second text starts with a combining accent, which joins the space before it in the file line.
    @Test(arguments: ["podcast", "\u{301}podcast"])
    func aCorrectionSurvivesASaveAndAnOpen(text: String) throws {
        var session = try session()
        try session.write(to: package)
        let old = try files()

        try session.correct([3], to: text)
        try session.write(to: package)

        let opened = try Session(contentsOf: package)
        let same = opened == session
        #expect(same)
        #expect(
            opened.words().map { Array($0.text.unicodeScalars) } == ["the", "-", text].map { Array($0.unicodeScalars) })
        let new = try files()
        #expect(new.count == 2 && new.filter { old[$0.key] != nil } == old, "the old file stays")
        let xml = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        #expect(xml.contains(#"version="8""#))
        #expect(new.values.allSatisfy { String(decoding: $0, as: UTF8.self).contains(#"version="1""#) })
    }

    /// C7. The same text again, typed with one space, is no edit.
    @Test func theSameTextAddsNoUndoEntryAndNoFile() throws {
        var history = History(try session())
        try history.session.write(to: package)
        let old = try files()

        let words = try history.edit { (session: inout Session) throws in
            try session.correct([1, 2, 3], to: "the - potcast !")
        }
        try history.session.write(to: package)
        #expect(words.map(\.text) == ["the", "-", "potcast  !"] && !history.canUndo)
        #expect(try files() == old)

        try history.edit { (session: inout Session) throws in try session.correct([1, 2, 3], to: "the - podcast !") }
        try history.session.write(to: package)
        #expect(history.canUndo)
        #expect(try files().count == 2)
    }

    /// C7. The words of each file of a split stereo clip share the time in the frames of that file.
    @Test func theShareFollowsEachFile() throws {
        var session = try splitStereoSession()
        try session.correct([1, 2], on: session.tracks[3].id, to: "overthere")
        try session.write(to: package)

        for session in [session, try Session(contentsOf: package)] {
            #expect(session.anchorRows("s") == ["4 600000 620000 overthere"])
            #expect(session.anchorRows("s L") == ["4 480000 500000 overthere"])
            #expect(session.anchorRows("s R") == ["4 480000 500000 overthere"])
            #expect(session.words().map(\.text) == ["overthere", "overthere"])
        }
    }
}
