import Foundation
import Testing

/// `dirigible transcript export` (decision 0061, criteria C11 and C12 of run 2026-10-22-take-sync).
struct TranscriptExportCommandTests {
    let package: TemporaryPackage

    /// A Whisper-shaped SRT with times exact to the millisecond: the export of a session with no
    /// edit gives these bytes.
    static let srt =
        "1\n00:00:01,000 --> 00:00:03,500\nHello there.\n\n2\n00:00:03,500 --> 00:00:05,120\nHow are you?\n\n"
        + "3\n00:00:50,004 --> 00:00:51,000\nFine, thanks.\n"

    /// Seven words of 300 ms from second 1, and one word after a pause of 1.5 s.
    static let words =
        #"{"words":[{"word":"We","start":1,"end":1.3},{"word":"had","start":1.3,"end":1.6},"#
        + #"{"word":"one","start":1.6,"end":1.9},{"word":"microphone","start":1.9,"end":2.2},"#
        + #"{"word":"and","start":2.2,"end":2.5},{"word":"two","start":2.5,"end":2.8},"#
        + #"{"word":"chairs.","start":2.8,"end":3.1},{"word":"Then","start":4.6,"end":4.9}]}"#

    init() throws { package = try TemporaryPackage(TranscriptCommandTests.session()) }

    /// Imports `text` as a file named `name` on the track `host`.
    func importText(_ text: String, name: String = "t.srt") async throws {
        let file = package.folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        let result = try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
        try #require(result.status == 0, "transcript import: \(result)")
    }

    /// Exports to `name` in the folder of the package, and gives the result and the file text.
    func export(_ name: String, _ more: String...) async throws -> (result: CLIResult, text: String?) {
        let out = package.folder.appending(path: name)
        let result = try await package.run(["transcript", "export", "PKG", "--out", out.path] + more)
        return (result, try? String(contentsOf: out, encoding: .utf8))
    }

    func clip(_ arguments: String...) async throws {
        let result = try await package.run(["clip"] + arguments)
        try #require(result.status == 0, "clip \(arguments): \(result)")
    }

    /// The words join into subtitles that a person can read. An SRT line has at most 32 characters, and
    /// a WebVTT line 65 (run 2026-12-29-readable-subtitles, C6).
    @Test func theWordsJoinIntoSubtitles() async throws {
        try await importText(Self.words, name: "t.json")

        let srt = try await export("out.srt")
        let vtt = try await export("out.vtt")

        #expect(srt.result == CLIResult(status: 0, stdout: "", stderr: ""), "\(srt.result)")
        #expect(
            srt.text
                == "1\n00:00:01,000 --> 00:00:03,100\nWe had one microphone and two\nchairs.\n\n"
                + "2\n00:00:04,600 --> 00:00:04,900\nThen\n")
        #expect(
            vtt.text
                == "WEBVTT\n\n00:00:01.000 --> 00:00:03.100\nWe had one microphone and two chairs.\n\n"
                + "00:00:04.600 --> 00:00:04.900\nThen\n")
    }

    /// `--each-word` gives one subtitle for each word, and leaves out and counts a word with no length
    /// (run 2026-12-29-readable-subtitles, C5).
    @Test func eachWordKeepsOneSubtitleForEachUnit() async throws {
        try await importText(
            #"{"words":[{"word":"We","start":1,"end":1.3},{"word":"had","start":1.3,"end":1.6},"#
                + #"{"word":"tea.","start":1.7,"end":1.7}]}"#, name: "t.json")

        let srt = try await export("out.srt", "--each-word")
        let vtt = try await export("out.vtt", "--each-word")

        let warning = "Warning: 1 subtitle has no length and is left out.\n"
        #expect(srt.result == CLIResult(status: 0, stdout: "", stderr: warning), "\(srt.result)")
        #expect(
            srt.text == "1\n00:00:01,000 --> 00:00:01,300\nWe\n\n2\n00:00:01,300 --> 00:00:01,600\nhad\n")
        #expect(
            vtt.text == "WEBVTT\n\n00:00:01.000 --> 00:00:01.300\nWe\n\n00:00:01.300 --> 00:00:01.600\nhad\n")
    }

    /// A `.txt` file has paragraphs and no times (run 2026-12-29-readable-subtitles, C7).
    @Test func theTextForm() async throws {
        try await importText(Self.words, name: "t.json")

        let text = try await export("out.txt")

        #expect(text.result == CLIResult(status: 0, stdout: "", stderr: ""), "\(text.result)")
        #expect(text.text == "We had one microphone and two chairs.\n\nThen\n")
    }

    /// C11. An SRT that was imported exports the same cues, with no edit, also when two cues overlap or
    /// have one start.
    @Test func anImportedSRTExportsTheSameCues() async throws {
        let srt =
            Self.srt + "\n4\n00:00:50,500 --> 00:00:52,000\nMe too.\n\n5\n00:00:50,500 --> 00:00:51,500\nAnd me.\n"
        try await importText(srt)

        let exported = try await export("out.srt")

        #expect(exported.result == CLIResult(status: 0, stdout: "", stderr: ""), "\(exported.result)")
        #expect(exported.text == srt)
    }

    /// C11. A ripple insert of 5 s at 0 moves each cue 5000 ms.
    @Test func aRippleInsertShiftsEachCue() async throws {
        try await importText(Self.srt)
        try await clip("ripple-insert", "PKG", "--at", "0", "--length", "240000")

        let exported = try await export("out.srt")

        #expect(
            exported.text
                == "1\n00:00:06,000 --> 00:00:08,500\nHello there.\n\n2\n00:00:08,500 --> 00:00:10,120\nHow are you?\n\n"
                + "3\n00:00:55,004 --> 00:00:56,000\nFine, thanks.\n")
    }

    /// C11. A ripple delete of 3 s to 4 s cuts the audio of the second cue: the first cue ends at
    /// the cut, the second starts there, and the third moves 1000 ms earlier.
    @Test func aCutThroughACueClampsIt() async throws {
        try await importText(Self.srt)
        try await clip("ripple-delete", "PKG", "--from", "144000", "--to", "192000")

        let exported = try await export("out.srt")

        #expect(
            exported.text
                == "1\n00:00:01,000 --> 00:00:03,000\nHello there.\n\n2\n00:00:03,000 --> 00:00:04,120\nHow are you?\n\n"
                + "3\n00:00:49,004 --> 00:00:50,000\nFine, thanks.\n")
    }

    /// C11. The extension picks WebVTT. A text with `&`, `<`, or `-->` is safe in both forms.
    @Test func theVTTForm() async throws {
        try await importText(
            #"{"words":[{"word":"R&B","start":1,"end":2},{"word":"1<2","start":3,"end":4},"#
                + #"{"word":"a-->b","start":5,"end":6}]}"#, name: "t.json")

        let vtt = try await export("out.vtt")
        let srt = try await export("out.srt")

        #expect(
            vtt.text
                == "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nR&amp;B\n\n00:00:03.000 --> 00:00:04.000\n1&lt;2\n\n"
                + "00:00:05.000 --> 00:00:06.000\na-&gt;b\n")
        #expect(
            srt.text
                == "1\n00:00:01,000 --> 00:00:02,000\nR&B\n\n2\n00:00:03,000 --> 00:00:04,000\n1<2\n\n"
                + "3\n00:00:05,000 --> 00:00:06,000\na->b\n")
    }

    /// C11. Two transcripts with no `--transcript` exit 1 and list the IDs; `--transcript` picks one.
    @Test func twoTranscriptsNeedTheOption() async throws {
        try await importText(Self.srt)
        try await importText("1\n00:01:00,000 --> 00:01:02,000\nAnother.\n", name: "u.srt")

        let none = try await export("out.srt")
        let second = try await export("two.srt", "--transcript", "2")
        let unknown = try await export("three.srt", "--transcript", "3")

        #expect(
            none.result
                == CLIResult(
                    status: 1, stdout: "",
                    stderr: "Error: The session has transcripts 1, 2. Give --transcript <id>.\n"), "\(none)")
        #expect(none.text == nil)
        #expect(second.text == "1\n00:01:00,000 --> 00:01:02,000\nAnother.\n")
        #expect(
            unknown.result
                == CLIResult(status: 1, stdout: "", stderr: "Error: The session has no transcript 3.\n"))
    }

    /// C11. An extension that is not .srt, .vtt, or .txt, `--each-word` with .txt, and a path inside a
    /// session package exit 64. A session with no transcript, and a text file of a transcript with no
    /// word on the timeline, exit 1. None writes a file.
    @Test func theRefusals() async throws {
        let other = try await export("out.md")
        let eachWord = try await export("out.txt", "--each-word")
        let none = try await export("out.srt")
        try await importText(Self.srt)
        let inside = try await package.run(
            "transcript", "export", "PKG", "--out", package.url.appending(path: "out.srt").path)
        try await clip("ripple-delete", "PKG", "--from", "0", "--to", "3000000")
        let empty = try await export("empty.txt")

        #expect(
            other.result.status == 64 && other.result.stderr.contains("--out must end in .srt, .vtt, or .txt."),
            "\(other)")
        #expect(
            eachWord.result.status == 64
                && eachWord.result.stderr.contains("--each-word needs a .srt or .vtt file."), "\(eachWord)")
        #expect(
            empty.result
                == CLIResult(status: 1, stdout: "", stderr: "Error: The transcript has no word on the timeline.\n"))
        #expect(
            none.result == CLIResult(status: 1, stdout: "", stderr: "Error: The session has no transcript.\n"))
        #expect(inside.status == 64 && inside.stderr.contains("must be outside the session package"), "\(inside)")
        #expect(other.text == nil && eachWord.text == nil && none.text == nil && empty.text == nil)
        #expect(!FileManager.default.fileExists(atPath: package.url.appending(path: "out.srt").path))
    }

    /// C12. An existing file is refused unless `--replace`: the old bytes stay. Control: with
    /// `--replace` the new cues replace them.
    @Test func anExistingFileIsRefusedUnlessReplace() async throws {
        try await importText(Self.srt)
        let out = package.folder.appending(path: "out.srt")
        try Data("old".utf8).write(to: out)

        let refused = try await export("out.srt")
        let replaced = try await export("out.srt", "--replace")

        #expect(refused.result == CLIResult(status: 2, stdout: "", stderr: "Error: \(out.path) exists.\n"))
        #expect(replaced.result.status == 0 && replaced.text == Self.srt, "\(replaced)")
    }
}
