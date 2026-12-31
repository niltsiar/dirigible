import DirigibleCore
import Foundation
import Testing

/// The tools `transcript_import`, `transcript_words`, and `transcript_cut` (run transcript-1,
/// criteria T3, T11, T17, and T21).
struct MCPTranscriptToolTests {
    var fixture: String { TranscriptCommandTests.fixture.path }

    /// A copy of the fixture of `TranscriptCommandTests`.
    func package() throws -> TemporaryPackage { try TemporaryPackage(TranscriptCommandTests.session()) }

    /// The text of each tool call, in order, on `package`.
    func call(_ calls: [(String, [String: Any])], on package: TemporaryPackage) async throws -> [(
        text: String, isError: Bool
    )] {
        let answers = try await mcp(
            calls.enumerated().map { index, call in
                toolCall(index, call.0, call.1.merging(["package": package.path]) { $1 })
            })
        return calls.indices.map { toolResult(answer(answers, id: $0)) }
    }

    /// T17: each tool gives the text of its command (stdout, then stderr) and the same session.xml.
    @Test func toolsGiveTheCommandTexts() async throws {
        let (tool, cli) = (try package(), try package())
        let match = "Sorry, let me say that again."
        let imported = try await call(
            [("transcript_import", ["path": fixture, "track": "host"]), ("transcript_words", ["match": match])],
            on: tool)
        let cliImport = try await cli.run("transcript", "import", "PKG", fixture, "--track", "host")
        let cliWords = try await cli.run("transcript", "words", "PKG", "--match", match)
        #expect(imported.map(\.text) == [cliImport.stdout, cliWords.stdout].map { String($0.dropLast()) })
        let named = TranscriptCommandTests.occurrences(cliWords)
        #expect(named.count == 6)

        let cut = try await call([("transcript_cut", ["occurrences": named])], on: tool)
        let cliCut = try await cli.run(["transcript", "cut", "PKG"] + named)
        #expect(cut.map(\.text) == [String(cliCut.stdout.dropLast())] && !cut[0].isError)
        #expect(try tool.holdsTheSameSession(as: cli), "the tools and the commands give the same session.xml")

        let stale = try await call([("transcript_cut", ["occurrences": named])], on: tool)
        let cliStale = try await cli.run(["transcript", "cut", "PKG"] + named)
        #expect(stale.map(\.text) == [errorText(cliStale)] && stale[0].isError)
        let malformed = try await call([("transcript_cut", ["occurrences": ["x"]])], on: tool)
        #expect(malformed[0].isError && malformed[0].text.contains("x is not a word"), "\(malformed)")

        let take = try TranscriptTakeImportTests.oneTake()
        let podcast = try TranscriptTakeImportTests.write(TranscriptCommandTests.podcast(["Ana", "Luis"]), in: take)
        let names = "The names of 2 speakers are not kept."
        let ofWhole = try await call([("transcript_import", ["path": podcast, "track": "host"])], on: try package())
        let ofTake = try await call([("transcript_import", ["path": podcast, "track": "t1", "take": 1])], on: take)
        #expect(ofWhole.map(\.text) == ["1\nImported 2 words.\n" + names])
        #expect(ofTake.map(\.text) == ["1\ntake 1: 2 words placed, 0 skipped\n" + names])
    }

    /// C25 of run ui-polish-release-10: the line with the other words comes after the ranges.
    @Test func aCutToolNamesTheWordsOfOtherTracks() async throws {
        let package = try package()
        let named = try await TranscriptCommandTests.hostOverGuest(in: package)

        let cut = try await call([("transcript_cut", ["occurrences": named])], on: package)

        #expect(cut[0].text == "480000 672000\nAlso cut guest (4): yes and then we" && !cut[0].isError, "\(cut)")
    }

    /// C10: `transcript_import` with `take` puts the words where the audio of the take is now. A ripple
    /// delete of the first 2 s skips the first word and moves the second 2 s earlier. A track with no
    /// audio of the take, and a take under 1, are refused with the session unchanged.
    @Test func aTakeImportSkipsCutAudio() async throws {
        let package = try TranscriptTakeImportTests.oneTake()
        let words = try TranscriptTakeImportTests.write(
            #"{"words":[{"word":"one","start":1,"end":2},{"word":"two","start":3,"end":4}]}"#, in: package)
        let cut = try await call([("clip_ripple_delete", ["from": [0], "to": [96_000]])], on: package)
        try #require(!cut[0].isError, "\(cut)")
        let before = try package.xml()

        let refused = try await call(
            [
                ("transcript_import", ["path": words, "track": "t2", "take": 1]),
                ("transcript_import", ["path": words, "track": "t1", "take": 0]),
            ], on: package)
        #expect(refused[0].isError && refused[0].text == "The track t2 has no audio of take 1 with a take time.")
        #expect(refused[1].isError && refused[1].text.contains("take"), "\(refused[1])")
        #expect(try package.xml() == before)

        let imported = try await call([("transcript_import", ["path": words, "track": "t1", "take": 1])], on: package)
        #expect(
            imported.map(\.text) == ["1\ntake 1: 1 word placed, 1 skipped (audio removed by an edit)"]
                && !imported[0].isError, "\(imported)")
        let rows = try await call([("transcript_words", [:])], on: package)
        #expect(rows[0].text.hasSuffix("\t48000\t96000\tt1\ttwo"), "\(rows)")
    }

    /// C11: `transcript_export` gives the text of the command and the same file, in each form, with `speakers` as the
    /// flags of the command. A bad extension, `each_word` for a text file, a file that exists, and a session with no
    /// transcript are tool errors.
    @Test(
        arguments: [
            ("vtt", false, nil), ("vtt", true, true), ("json", false, nil), ("json", true, true),
            ("txt", false, true), ("txt", false, false),
        ] as [(String, Bool, Bool?)])
    func transcriptExportWritesTheFileOfTheCommand(form: String, eachWord: Bool, speakers: Bool?) async throws {
        let (tool, cli) = (try package(), try package())
        let source = try TranscriptTakeImportTests.write(TranscriptExportCommandTests.words, in: tool)
        for package in [tool, cli] {
            _ = try await package.run("transcript", "import", "PKG", source, "--track", "host")
            _ = try await package.run("transcript", "import", "PKG", source, "--track", "guest")
            try package.edit { try $0.setMuted(true, tracks: ["guest"]) }
        }
        var names: [String: Any] = [:]
        if let speakers { names["speakers"] = speakers }
        let flag = speakers.map { [$0 ? "--speakers" : "--no-speakers"] } ?? []
        let (toolOut, cliOut) = (tool.folder.appending(path: "a.\(form)"), cli.folder.appending(path: "b.\(form)"))

        let results = try await call(
            [
                ("transcript_export", names.merging(["out": toolOut.path, "each_word": eachWord]) { $1 }),
                ("transcript_export", ["out": toolOut.path, "each_word": eachWord]),
                ("transcript_export", ["out": toolOut.path + ".md"]),
                ("transcript_export", ["out": toolOut.path + ".txt", "each_word": true]),
            ], on: tool)
        let command = try await cli.run(
            ["transcript", "export", "PKG", "--out", cliOut.path] + (eachWord ? ["--each-word"] : []) + flag)

        let warning = "Warning: 1 track is muted or not soloed and is not in the export."
        #expect(command.status == 0 && command.stderr == warning + "\n", "\(command)")
        #expect(results[0].text == warning && !results[0].isError, "\(results)")
        let written = try String(contentsOf: toolOut, encoding: .utf8)
        #expect(try written == String(contentsOf: cliOut, encoding: .utf8))
        #expect(written.contains("host") == (speakers ?? true), "the names of \(written)")
        #expect(results[1].isError && results[1].text == "\(toolOut.path) exists.", "\(results[1])")
        #expect(results[2].isError && results[2].text == "out must end in .srt, .vtt, .json, or .txt.", "\(results[2])")
        #expect(
            results[3].isError && results[3].text == "each_word needs a .srt, .vtt, or .json file.", "\(results[3])")
        let empty = try await call(
            [("transcript_export", ["out": tool.folder.appending(path: "c.srt").path])], on: try package())
        #expect(empty[0].isError && empty[0].text == "The session has no transcript.", "\(empty)")
    }

    /// C9: a refusal of `transcript_export` names the transcripts with the argument of the tool, and writes no file.
    @Test func theExportRefusalsNameTheArgumentOfTheTool() async throws {
        let package = try package()
        for (word, track) in [("Hello.", "host"), ("Goodbye.", "guest")] {
            let words = #"{"words":[{"word":"\#(word)","start":1,"end":2}]}"#
            let source = try TranscriptTakeImportTests.write(words, in: package, name: "\(track).json")
            _ = try await package.run("transcript", "import", "PKG", source, "--track", track)
        }
        let out = package.folder.appending(path: "a.srt").path
        try package.edit { try $0.setMuted(true, tracks: ["host", "guest"]) }
        let muted = try await call([("transcript_export", ["out": out])], on: package)
        let files = try FileManager.default.contentsOfDirectory(
            at: package.url.appending(path: "Transcripts"), includingPropertiesForKeys: nil)
        let second = try files.first { try String(contentsOf: $0, encoding: .utf8).contains("Goodbye.") }
        try Data("x".utf8).write(to: try #require(second))
        let damaged = try await call([("transcript_export", ["out": out])], on: package)

        let unheard = "Every track with words is muted or not soloed. Turn off Mute and Solo"
        let lost = "Transcript 2 (guest.json) did not load: its file is missing or damaged. Import the transcript again"
        #expect(muted[0].isError && muted[0].text == unheard + ", or give transcript: 1 (host.json), 2 (guest.json).")
        #expect(damaged[0].isError && damaged[0].text == lost + ", or give transcript: 1 (host.json).")
        #expect(!FileManager.default.fileExists(atPath: out))
    }
}
