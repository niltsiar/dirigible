import DirigibleCore
import Foundation
import Testing

/// Two cues in the first 10 s.
private let guest = "1\n00:00:02,000 --> 00:00:03,000\nI am fine.\n\n2\n00:00:06,000 --> 00:00:07,000\nAnd you there?\n"
/// The SRT file of `importBoth` with the names.
private let both =
    "1\n00:00:01,000 --> 00:00:03,500\nhost: Hello there.\n\n2\n00:00:02,000 --> 00:00:03,000\nguest: I am fine.\n\n"
    + "3\n00:00:03,500 --> 00:00:05,120\nhost: How are you?\n\n"
    + "4\n00:00:06,000 --> 00:00:07,000\nguest: And you there?\n\n"
    + "5\n00:00:50,004 --> 00:00:51,000\nhost: Fine, thanks.\n"
/// The SRT file of `importBoth` with only the track `host`.
private let onlyHost =
    "1\n00:00:01,000 --> 00:00:03,500\nhost: Hello there.\n\n2\n00:00:03,500 --> 00:00:05,120\nHow are you?\n\n"
    + "3\n00:00:50,004 --> 00:00:51,000\nFine, thanks.\n"
/// The text file of `importBoth` with the names, and of `host` alone with no name.
private let bothText =
    "host: Hello there.\n\nguest: I am fine.\n\nhost: How are you?\n\nguest: And you there?\n\nhost: Fine, thanks.\n"
private let hostText = "Hello there. How are you?\n\nFine, thanks.\n"
private let oneUnheard = "Warning: 1 track is muted or not soloed and is not in the export.\n"

/// `file` of `importBoth` with no names.
private func withoutNames(_ file: String) -> String {
    file.replacing("host: ", with: "").replacing("guest: ", with: "")
}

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

    /// Imports `text` as a file named `name` on `track`.
    func importText(_ text: String, name: String = "t.srt", track: String = "host") async throws {
        let file = package.folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        let result = try await package.run("transcript", "import", "PKG", file.path, "--track", track)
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

    /// Imports `srt` on the track `host` and `guest` on the track `guest`.
    func importBoth() async throws {
        try await importText(Self.srt)
        try await importText(guest, name: "u.srt", track: "guest")
    }

    /// C9. With no number, the file has the cues of each transcript in start order, with its speaker, on the tracks
    /// that you hear. A warning counts the others. A number gives one transcript, also from a muted track.
    @Test(
        arguments: [
            ([], [], both, ""), (["guest"], [], onlyHost, oneUnheard), ([], ["host"], onlyHost, oneUnheard),
        ] as [([TrackID], [TrackID], String, String)])
    func twoTranscriptsGiveOneFile(muted: [TrackID], soloed: [TrackID], expected: String, warning: String)
        async throws
    {
        try await importBoth()
        try package.edit { session in
            try session.setMuted(true, tracks: muted)
            try session.setSoloed(true, tracks: soloed)
        }

        let all = try await export("out.srt")
        let second = try await export("two.srt", "--transcript", "2")
        let unknown = try await export("three.srt", "--transcript", "3")

        #expect(all.result == CLIResult(status: 0, stdout: "", stderr: warning), "\(all.result)")
        #expect(all.text == expected)
        #expect(second.result == CLIResult(status: 0, stdout: "", stderr: ""), "\(second.result)")
        #expect(second.text == guest)
        #expect(
            unknown.result
                == CLIResult(status: 1, stdout: "", stderr: "Error: The session has no transcript 3.\n"))
    }

    /// A third track `copy` with the first 10 s of the audio of `host`, `delay` frames later.
    func copyHost(delay: Frames) throws {
        try package.edit { session in
            try session.addTrack("copy", name: "Copy", layout: .mono)
            try session.place(Clip(id: "C", file: "h", start: delay, offset: 0, length: 480_000), on: "copy")
        }
    }

    /// C9. A cue that shows at one start on two tracks is there one time, for the first track that you hear.
    @Test func aCueOfAMutedTrackShowsForTheOtherTrack() async throws {
        try await importBoth()
        try copyHost(delay: 0)
        let heard = try await export("heard.txt")
        try package.edit { try $0.setMuted(true, tracks: ["host"]) }
        let muted = try await export("muted.txt")

        #expect(heard.text == bothText)
        #expect(
            muted.text == "Copy: Hello there.\n\nguest: I am fine.\n\nCopy: How are you?\n\nguest: And you there?\n")
        #expect(muted.result == CLIResult(status: 0, stdout: "", stderr: oneUnheard), "\(muted.result)")
    }

    enum Voices { case one, two, mutedGuest, soloedHost, hiddenGuest }

    /// C10. The names are on with two or more transcripts on the timeline and no number. Mute and solo do not change
    /// this, and a transcript whose words are all under trimmed audio does not count.
    @Test(
        arguments: [
            (Voices.one, [], hostText, ""), (.one, ["--speakers"], "host: " + hostText, ""),
            (.one, ["--no-speakers"], hostText, ""), (.two, [], bothText, ""), (.two, ["--speakers"], bothText, ""),
            (.two, ["--no-speakers"], withoutNames(bothText), ""), (.mutedGuest, [], "host: " + hostText, oneUnheard),
            (.soloedHost, [], "host: " + hostText, oneUnheard), (.hiddenGuest, [], hostText, ""),
        ] as [(Voices, [String], String, String)])
    func theSpeakersOption(voices: Voices, flags: [String], expected: String, warning: String) async throws {
        if voices == .one { try await importText(Self.srt) } else { try await importBoth() }
        try package.edit { session in
            switch voices {
            case .one, .two: break
            case .mutedGuest: try session.setMuted(true, tracks: ["guest"])
            case .soloedHost: try session.setSoloed(true, tracks: ["host"])
            case .hiddenGuest: try session.clear(0..<480_000, on: ["guest"])
            }
        }

        let out = package.folder.appending(path: "out.txt")
        let result = try await package.run(["transcript", "export", "PKG", "--out", out.path] + flags)

        #expect(result == CLIResult(status: 0, stdout: "", stderr: warning), "\(result)")
        #expect(try String(contentsOf: out, encoding: .utf8) == expected)
    }

    /// C10. `--each-word` has the names too.
    @Test func eachWordHasTheNames() async throws {
        try await importBoth()

        let named = try await export("out.srt", "--each-word")
        let bare = try await export("bare.srt", "--each-word", "--no-speakers")

        #expect(named.text == both)
        #expect(bare.text == withoutNames(both))
    }

    /// C2 and C10. Mute leaves one transcript, and it shows on two tracks 150 ms apart: with no names too, no
    /// subtitle has the words of both tracks.
    @Test func theWordsStayWithTheirTrackWithNoNames() async throws {
        try await importText(Self.words, name: "t.json")
        try await importText(guest, name: "u.srt", track: "guest")
        try copyHost(delay: 7_200)
        try package.edit { try $0.setMuted(true, tracks: ["guest"]) }

        let bare = try await export("bare.txt", "--no-speakers")

        #expect(
            bare.text
                == "We had one microphone and two chairs.\n\nWe had one microphone and two chairs.\n\nThen\n\nThen\n")
    }

    /// C9. A file of all transcripts with no word that you hear, or with a damaged transcript, is refused with the
    /// transcripts that can be exported alone.
    @Test func theRefusalsListTheTranscripts() async throws {
        try await importBoth()
        let list = "or give --transcript <id>: 1 (t.srt), 2 (u.srt)."
        let unheard = CLIResult(
            status: 1, stdout: "",
            stderr: "Error: Every track with words is muted or not soloed. Turn off Mute and Solo, \(list)\n")
        try package.edit { try $0.setMuted(true, tracks: ["host", "guest"]) }
        let muted = try await export("muted.srt")
        try package.edit { session in
            try session.setMuted(false, tracks: ["host", "guest"])
            try session.addTrack("music", name: "Music", layout: .mono)
            try session.setSoloed(true, tracks: ["music"])
        }
        let soloed = try await export("soloed.srt")

        let files = try FileManager.default.contentsOfDirectory(
            at: package.url.appending(path: "Transcripts"), includingPropertiesForKeys: nil)
        let file = try files.first { try String(contentsOf: $0, encoding: .utf8).contains("I am fine.") }
        try Data("x".utf8).write(to: try #require(file))
        let damaged = try await export("damaged.srt")
        let second = try await export("second.srt", "--transcript", "2")
        let first = try await export("first.srt", "--transcript", "1")

        let lost =
            "Error: Transcript 2 (u.srt) did not load: its file is missing or damaged. Import the transcript again"
        #expect(muted.result == unheard, "\(muted.result)")
        #expect(soloed.result == unheard, "\(soloed.result)")
        #expect(
            damaged.result
                == CLIResult(status: 1, stdout: "", stderr: lost + ", or give --transcript <id>: 1 (t.srt).\n"),
            "\(damaged.result)")
        #expect(second.result == CLIResult(status: 1, stdout: "", stderr: lost + ".\n"), "\(second.result)")
        #expect(muted.text == nil && soloed.text == nil && damaged.text == nil && second.text == nil)
        #expect(first.text == Self.srt)
    }

    /// C11. An extension that is not .srt, .vtt, .json, or .txt, `--each-word` with .txt, and a path inside a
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
            other.result.status == 64 && other.result.stderr.contains("--out must end in .srt, .vtt, .json, or .txt."),
            "\(other)")
        #expect(
            eachWord.result.status == 64
                && eachWord.result.stderr.contains("--each-word needs a .srt, .vtt, or .json file."), "\(eachWord)")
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
