import DirigibleCore
import Foundation
import Testing

/// `dirigible transcript correct` (run correct-words, criterion C10).
struct TranscriptCorrectCommandTests {
    let package: TemporaryPackage

    init() throws { package = try TemporaryPackage(Self.session()) }

    /// `TranscriptCommandTests.session` with "pod" at 48000, "cast" at 72000, and "today" at 96000, each 0.5 s, on
    /// the host track.
    static func session() throws -> Session {
        var session = try TranscriptCommandTests.session()
        let words =
            #"{"words":[{"word":"pod","start":1,"end":1.5},{"word":"cast","start":1.5,"end":2},"#
            + #"{"word":"today","start":2,"end":2.5}]}"#
        _ = try session.importTranscript(
            TranscriptFile(data: Data(words.utf8)), name: "words.json", track: "host", at: 0)
        return session
    }

    static let words = ["1.1.48000@H", "1.2.72000@H", "1.3.96000@H"]

    /// The rows are all words of the place of the call, also the unchanged "today". The same text again changes
    /// nothing. A text that starts with "-" is the value of `--text`, not an option.
    @Test func correctWritesTheNewRows() async throws {
        let corrected = try await package.run(
            ["transcript", "correct", "PKG"] + Self.words + ["--text", "podcast today"])

        let rows = "1.5.48000@H\t48000\t96000\thost\tpodcast\n1.3.96000@H\t96000\t120000\thost\ttoday\n"
        #expect(corrected == CLIResult(status: 0, stdout: rows, stderr: ""))
        #expect(try package.read().words().map(\.text) == ["podcast", "today"])
        let xml = try package.xml()

        let same = try await package.run(
            ["transcript", "correct", "PKG", "1.5.48000@H", "1.3.96000@H", "--text", "podcast today"])
        #expect(same == CLIResult(status: 0, stdout: rows, stderr: ""))
        #expect(try package.xml() == xml)

        let dashed = try await package.run("transcript", "correct", "PKG", "1.3.96000@H", "--text", "-today")
        #expect(dashed == CLIResult(status: 0, stdout: "1.3.96000@H\t96000\t120000\thost\t-today\n", stderr: ""))
    }

    @Test func anEmptyTextRemovesTheWords() async throws {
        let two = try await package.run("transcript", "correct", "PKG", Self.words[0], Self.words[1], "--text", "")
        #expect(two == CLIResult(status: 0, stdout: "Removed 2 words.\n", stderr: ""))
        #expect(try package.read().words().map(\.text) == ["today"])

        let last = try await package.run("transcript", "correct", "PKG", Self.words[2], "--text", " ")
        #expect(last == CLIResult(status: 0, stdout: "Removed 1 word.\n", stderr: ""))
        #expect(try package.read().words().isEmpty)
    }

    /// A bad occurrence and a missing argument are usage errors (exit 64). A refused correction exits 1. None
    /// changes a file.
    @Test func aRefusedCorrectionChangesNothing() async throws {
        let before = try package.xml()

        let bad = try await package.run("transcript", "correct", "PKG", "1.1@H", "--text", "a")
        #expect(bad.status == 64 && bad.stderr.contains("1.1@H is not a word"), "\(bad)")
        let none = try await package.run("transcript", "correct", "PKG", "--text", "a")
        #expect(none.status == 64 && none.stderr.contains("Missing expected argument '<occurrences> ...'"), "\(none)")
        let noText = try await package.run("transcript", "correct", "PKG", Self.words[0])
        #expect(noText.status == 64 && noText.stderr.contains("--text"), "\(noText)")

        let apart = try await package.run(
            "transcript", "correct", "PKG", Self.words[0], Self.words[2], "--text", "a b")
        #expect(apart.status == 1 && apart.stderr.contains("next to each other"), "\(apart)")
        let control = try await package.run("transcript", "correct", "PKG", Self.words[0], "--text", "a\u{7}")
        #expect(control.status == 1 && control.stderr.contains("has a control character"), "\(control)")
        #expect(try package.xml() == before)
    }
}
