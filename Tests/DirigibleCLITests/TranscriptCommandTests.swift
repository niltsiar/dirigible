import DirigibleCore
import Foundation
import Testing

/// `dirigible transcript import`, `words`, and `cut` (run transcript-1, criteria T3, T10 to T12,
/// T20, and T21).
struct TranscriptCommandTests {
    let package: TemporaryPackage

    /// The E38 transcript of the eval: 95 words in 11 segments, from 6.0 s to 81.22 s.
    static let fixture = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../scripts/eval/agent-transcript.json").standardized

    init() throws { package = try TemporaryPackage(Self.session()) }

    /// Tracks "host" and "guest" with a clip each over `length` frames of their own file (100 s).
    static func session(length: Frames = 4_800_000) throws -> Session {
        var session = Session(sampleRate: 48_000)
        for (track, file) in [("host", "h"), ("guest", "g")] {
            try session.addTrack(TrackID(track), name: track, layout: .mono)
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: length))
            try session.place(
                Clip(id: ClipID(file.uppercased()), file: FileID(file), start: 0, offset: 0, length: length),
                on: TrackID(track))
        }
        return session
    }

    /// The first column of each row of `words`.
    static func occurrences(_ result: CLIResult) -> [String] {
        result.stdout.split(separator: "\n").map { String($0.split(separator: "\t")[0]) }
    }

    /// T10 end to end: import on the host track, find two sentences with --match, cut them in one
    /// call. Both tracks lose the same frames.
    @Test func importThenCutTwoSentences() async throws {
        #expect(
            try await package.run("transcript", "import", "PKG", Self.fixture.path, "--track", "host")
                == CLIResult(status: 0, stdout: "1\nImported 95 words.\n", stderr: ""))
        let first = try await package.run("transcript", "words", "PKG", "--match", "Sorry, let me say that again.")
        let second = try await package.run(
            "transcript", "words", "PKG", "--match", "Oops, I lost my notes for a second.")
        #expect(first.stdout.hasPrefix("1.33.1497600@H\t1497600\t1514400\thost\tSorry,\n"), "\(first.stdout)")
        let named = Self.occurrences(first) + Self.occurrences(second)
        #expect(named.count == 14)

        let cut = try await package.run(["transcript", "cut", "PKG"] + named)

        #expect(cut == CLIResult(status: 0, stdout: "1497600 1605600\n2803200 2942880\n", stderr: ""))
        let session = try package.read()
        for track in ["host", "guest"] as [TrackID] {
            #expect(session.track(track)?.clips.last?.end == 4_552_320, "track \(track) loses 247 680 frames")
        }
        #expect(try await package.run("transcript", "words", "PKG", "--match", "let me say").stdout == "No words.\n")
    }

    /// Imports a host word of 4 s and four guest words under it, and gives the occurrence of the host word.
    static func hostOverGuest(in package: TemporaryPackage) async throws -> [String] {
        let host = #"{"words":[{"word":"well","start":10,"end":14}]}"#
        let guest =
            #"{"words":[{"word":"yes","start":10.5,"end":11},{"word":"and","start":11.5,"end":12},"#
            + #"{"word":"then","start":12.5,"end":13},{"word":"we","start":13.2,"end":13.6}]}"#
        for (track, words) in [("host", host), ("guest", guest)] {
            let file = try TranscriptTakeImportTests.write(words, in: package, name: "\(track).json")
            let imported = try await package.run("transcript", "import", "PKG", file, "--track", track)
            try #require(imported.status == 0, "\(imported)")
        }
        return occurrences(try await package.run("transcript", "words", "PKG", "--track", "host"))
    }

    /// C25 of run ui-polish-release-10: the ranges stay alone on stdout, and one line on stderr has all the other words.
    @Test func aCutNamesTheWordsOfOtherTracks() async throws {
        let named = try await Self.hostOverGuest(in: package)

        let cut = try await package.run(["transcript", "cut", "PKG"] + named)

        #expect(
            cut
                == CLIResult(
                    status: 0, stdout: "480000 672000\n", stderr: "Also cut guest (4): yes and then we\n"))
        #expect(try package.read().words().isEmpty)
    }

    /// T21: `-` reads stdin, with the name `transcript` or `--name`.
    @Test func importReadsStdin() async throws {
        let result = try await dirigible(
            ["transcript", "import", package.path, "-", "--track", "host", "--name", "episode.json"],
            input: Self.fixture)
        #expect(result == CLIResult(status: 0, stdout: "1\nImported 95 words.\n", stderr: ""))
        #expect(try package.read().words().count == 95)
        let xml = String(decoding: try package.xml(), as: UTF8.self)
        #expect(xml.contains(#"<transcript id="1" name="episode.json" file=""#))
    }

    /// T5: the skipped words go to stderr; the ID and the count go to stdout.
    @Test func importReportsTheSkippedWords() async throws {
        try package.edit { session in try session.clear(1_440_000..<4_800_000, on: ["host"]) }
        let words = #"{"words":[{"word":"a","start":1,"end":2},{"word":"b","start":40,"end":41},{"word":"c"}]}"#
        let file = package.folder.appending(path: "t.json")
        try Data(words.utf8).write(to: file)
        #expect(
            try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
                == CLIResult(
                    status: 0, stdout: "1\nImported 1 word.\n",
                    stderr: "Skipped 1 word with no clip under it.\nSkipped 1 word with no time.\n"))
    }

    /// A Podcasting 2.0 JSON file with one word of 1 s for each name, from second 1.
    static func podcast(_ speakers: [String]) -> String {
        let segments = speakers.enumerated().map { index, name in
            #"{"speaker":"\#(name)","startTime":\#(index + 1),"endTime":\#(index + 2),"body":"Yes."}"#
        }
        return #"{"version":"1.0.0","segments":[\#(segments.joined(separator: ","))]}"#
    }

    /// C11 of run transcript-json: with two speakers or more, the last line says that the names are not kept, also
    /// for a take. One speaker gives no line.
    @Test(
        arguments: [
            (["Ana", "Luis", "Ana"], "The names of 2 speakers are not kept.\n"), (["Ana", "Ana", "Ana"], ""),
        ])
    func importReportsTheSpeakers(speakers: [String], report: String) async throws {
        let file = package.folder.appending(path: "t.json")
        try Data(Self.podcast(speakers).utf8).write(to: file)
        #expect(
            try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
                == CLIResult(status: 0, stdout: "1\nImported 3 words.\n", stderr: report))
        let take = try TranscriptTakeImportTests.oneTake()
        #expect(
            try await take.run("transcript", "import", "PKG", file.path, "--track", "t1", "--take", "1")
                == CLIResult(status: 0, stdout: "1\ntake 1: 3 words placed, 0 skipped\n", stderr: report))
    }

    /// A Whisper file with words and one segment with no word times counts words, and says that the file has cues too. An
    /// empty segment is no cue.
    @Test(
        arguments: [
            ("And tea.", 3, ": the file has cues too, and a cut removes a whole cue."), ("", 2, ""),
        ])
    func importReportsSomeCues(text: String, count: Int, note: String) async throws {
        let file = package.folder.appending(path: "t.json")
        let words = #"{"words":[{"word":" We","start":1,"end":2},{"word":" had","start":2,"end":3}]}"#
        try Data(#"{"segments":[\#(words),{"start":3,"end":4,"text":"\#(text)"}]}"#.utf8).write(to: file)

        let whole = try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
        let take = try TranscriptTakeImportTests.oneTake()
        let inTake = try await take.run("transcript", "import", "PKG", file.path, "--track", "t1", "--take", "1")

        let end = note.isEmpty ? "." : note
        #expect(whole == CLIResult(status: 0, stdout: "1\nImported \(count) words\(end)\n", stderr: ""))
        #expect(
            inTake == CLIResult(status: 0, stdout: "1\ntake 1: \(count) words placed, 0 skipped\(note)\n", stderr: ""))
    }

    /// Code gate 2 item 2: a word with no length stays matchable text, and a cut of only that word
    /// exits 1 with the nothing-to-cut text and changes nothing.
    @Test func cutOfAWordWithNoLengthExits1() async throws {
        let file = package.folder.appending(path: "t.json")
        try Data(#"{"words":[{"word":"a","start":1,"end":1.5},{"word":"zero","start":2,"end":2}]}"#.utf8).write(
            to: file)
        _ = try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
        let word = Self.occurrences(try await package.run("transcript", "words", "PKG", "--match", "zero"))
        let before = try package.xml()

        #expect(
            try await package.run(["transcript", "cut", "PKG"] + word)
                == CLIResult(status: 1, stdout: "", stderr: "Error: the words have no audio to cut.\n"))
        #expect(try package.xml() == before)
    }

    /// Code gate 2 item 1: room tone from one host file under two gaps, with other guest speech over
    /// each. The second region repeats audio that the first gave, so its word is dropped and counted.
    @Test func importCountsTheRepeatedWords() async throws {
        try package.edit { session in
            try session.clear(0..<4_800_000, on: ["host"])
            try session.place(Clip(id: "R1", file: "h", start: 0, offset: 0, length: 480_000), on: "host")
            try session.place(Clip(id: "R2", file: "h", start: 2_400_000, offset: 0, length: 480_000), on: "host")
        }
        let file = package.folder.appending(path: "t.json")
        try Data(#"{"words":[{"word":"um","start":1,"end":1.5},{"word":"yes","start":51,"end":51.5}]}"#.utf8)
            .write(to: file)
        #expect(
            try await package.run("transcript", "import", "PKG", file.path, "--track", "host")
                == CLIResult(
                    status: 0, stdout: "1\nImported 1 word.\n",
                    stderr: "Skipped 1 word over audio that an earlier clip already gave.\n"))
    }

    /// T3: a file that is not a transcript, one in another encoding, and one with no timed word, exit 1 with the file
    /// and the reason, and change nothing.
    @Test func badFileChangesNothing() async throws {
        let before = try package.xml()
        let text = package.folder.appending(path: "notes.txt")
        try Data("not a transcript".utf8).write(to: text)
        let latin = package.folder.appending(path: "latin.srt")
        try #require("1\n00:00:01,000 --> 00:00:02,000\nOlé".data(using: .windowsCP1252)).write(to: latin)
        let untimed = package.folder.appending(path: "untimed.json")
        try Data(#"{"words":[{"word":"a"}]}"#.utf8).write(to: untimed)
        #expect(
            try await package.run("transcript", "import", "PKG", text.path, "--track", "host")
                == CLIResult(
                    status: 1, stdout: "",
                    stderr:
                        "Error: \(text.path): the file is not WebVTT, SRT, Whisper JSON, or Podcasting 2.0 JSON.\n"))
        #expect(
            try await package.run("transcript", "import", "PKG", latin.path, "--track", "host")
                == CLIResult(
                    status: 1, stdout: "",
                    stderr:
                        "Error: \(latin.path): the file is not UTF-8 text. Save it as UTF-8, then import it again.\n"))
        #expect(
            try await package.run("transcript", "import", "PKG", untimed.path, "--track", "host")
                == CLIResult(status: 1, stdout: "", stderr: "Error: \(untimed.path): no word has a usable time.\n"))
        #expect(try await package.run("transcript", "import", "PKG", Self.fixture.path, "--track", "zz").status == 1)
        #expect(try package.xml() == before)
    }

    /// T11: a token that does not parse, and no token, are usage errors (exit 64), with no change.
    @Test func cutRefusesAMalformedToken() async throws {
        _ = try await package.run("transcript", "import", "PKG", Self.fixture.path, "--track", "host")
        let before = try package.xml()
        let bad = try await package.run("transcript", "cut", "PKG", "1.33@H")
        #expect(bad.status == 64 && bad.stderr.contains("1.33@H is not a word"), "\(bad)")
        #expect(try await package.run("transcript", "cut", "PKG").status == 64)
        #expect(try package.xml() == before)
    }

    /// The error text of a token that an edit made stale.
    static func stale(_ token: String) -> String {
        "no word \(token) on the timeline: it is not there now, or an edit changed it. Read the words again, "
            + "then try again."
    }

    /// T12: --match keeps whole words of one track, with case and punctuation ignored.
    @Test func wordsMatchAPhrase() async throws {
        _ = try await package.run("transcript", "import", "PKG", Self.fixture.path, "--track", "host")
        let result = try await package.run("transcript", "words", "PKG", "--match", "welcome to THE show")
        #expect(
            result.stdout == "1.1.288000@H\t288000\t308160\thost\tWelcome\n1.2.312000@H\t312000\t324000\thost\tto\n"
                + "1.3.327840@H\t327840\t341760\thost\tthe\n1.4.345600@H\t345600\t360960\thost\tshow.\n")
        let json = try await package.run("transcript", "words", "PKG", "--match", "welcome", "--json")
        let object = try JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any]
        let rows = object?["words"] as? [[String: Any]]
        #expect(object?["more"] as? Int == 0 && rows?.count == 1)
        #expect(rows?.first?["occurrence"] as? String == "1.1.288000@H" && rows?.first?["text"] as? String == "Welcome")
        #expect(rows?.first?["start"] as? Int == 288_000 && rows?.first?["track"] as? String == "host")
    }

    /// T12: --from and --to keep the words that touch the range; one without the other is a usage
    /// error; an unknown --track exits 1.
    @Test func wordsInARange() async throws {
        _ = try await package.run("transcript", "import", "PKG", Self.fixture.path, "--track", "host")
        let result = try await package.run("transcript", "words", "PKG", "--from", "310000", "--to", "330000")
        #expect(Self.occurrences(result) == ["1.2.312000@H", "1.3.327840@H"])
        #expect(try await package.run("transcript", "words", "PKG", "--from", "310000").status == 64)
        #expect(try await package.run("transcript", "words", "PKG", "--track", "guest").stdout == "No words.\n")
        #expect(try await package.run("transcript", "words", "PKG", "--track", "zz").status == 1)
    }
}
