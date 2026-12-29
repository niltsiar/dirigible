import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleMCP

/// File > Export Transcript (run 2026-10-22-take-sync, C16) on a real session window of 10 s. The
/// save panel is a stub that keeps its answer until the test gives it, as the panel waits for Save.
/// The file of the command is the one that `TranscriptExportWork` writes with the CLI spelling: the
/// render and the write of `dirigible transcript export`, after `Session(contentsOf:)` of the package.
@Suite(.serialized) @MainActor struct TranscriptExportMenuTests {
    /// One call of the save panel: the default name, the transcripts, and its answer.
    struct PanelCall {
        let name: String
        let transcripts: [String]
        let answer: @MainActor (TranscriptTarget?) -> Void
    }

    @MainActor final class Panel {
        var calls: [PanelCall] = []
    }

    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let panel = Panel()

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        let panel = panel
        app.chooseTranscriptExport = { _, name, transcripts, done in
            panel.calls.append(
                PanelCall(name: name, transcripts: transcripts.map { "\($0.id.number) \($0.name)" }, answer: done))
        }
    }

    /// The Whisper words of the transcript `Host` (0.01 s to 0.02 s) and `Guest` (5.01 s to 5.5 s).
    static let host = #"{"words":[{"word":"one","start":0.01,"end":0.02},{"word":"two","start":0.11,"end":0.12}]}"#
    static let guest = #"{"words":[{"word":"guest","start":5.01,"end":5.5}]}"#
    static let srt = TranscriptForm.subtitles(.srt, eachWord: false)

    func importTranscript(_ name: String, _ words: String, into session: inout Session) throws {
        try session.importTranscript(TranscriptFile(data: Data(words.utf8)), name: name, track: "t1", at: 0)
    }

    /// A window of a package with track `t1`, a clip of 10 s, and the transcripts.
    func window(_ transcripts: [(String, String)] = [("Host", host)]) async throws -> (SessionWindow, Studio, URL) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 10, audio: true)
        var session = try Session(contentsOf: package)
        for (name, words) in transcripts { try importTranscript(name, words, into: &session) }
        try session.write(to: package)
        let model = await app.open(package)
        let studio = try #require(await model.opened() ? model.studio : nil)
        return (model, studio, package)
    }

    /// The file of `dirigible transcript export <package> --out <out> [--each-word]`.
    func commandFile(_ package: URL, _ out: String, eachWord: Bool) throws -> Data {
        let url = folder.url.appending(path: out)
        let work = try TranscriptExportWork(
            out: url.path, transcript: nil, eachWord: eachWord, replace: false, spelling: .cli)
        _ = try work.run(package, path: package.path)
        return try Data(contentsOf: url)
    }

    /// C16, the first test. An agent inserts 1 s at 0 while the panel shows: the file has the
    /// session of the Save click. Control: the session of the panel open gives the old times. Each
    /// answer of the panel gives the file of the command with the same choice.
    @Test(arguments: [
        (TranscriptForm.subtitles(.srt, eachWord: false), "1\n00:00:01,010 --> 00:00:01,120\none two\n"),
        (
            TranscriptForm.subtitles(.srt, eachWord: true),
            "1\n00:00:01,010 --> 00:00:01,020\none\n\n2\n00:00:01,110 --> 00:00:01,120\ntwo\n"
        ),
        (TranscriptForm.text, "one two\n"),
    ])
    func theMenuWritesTheFileOfTheCommand(form: TranscriptForm, expected: String) async throws {
        let (model, studio, package) = try await window()
        let file = folder.url.appending(path: "chosen.\(form.pathExtension)")
        model.run(.exportTranscript)
        let call = try #require(panel.calls.first, "the panel showed")
        #expect(call.name == "timeline" && call.transcripts == ["1 Host"])
        let agent = AgentName(title: "Claude Code", clientName: "claude-code")
        try studio.edit(ripple: true, agent: agent) { session throws(SessionError) in
            try session.rippleInsert(48_000, at: 0, on: ["t1"], naming: [])
        }
        call.answer(TranscriptTarget(url: file, form: form, transcript: 1))
        await until("the file is written") { FileManager.default.fileExists(atPath: file.path) }
        await studio.serialized {}
        let eachWord = form == .subtitles(.srt, eachWord: true)
        let command = try commandFile(package, "command.\(form.pathExtension)", eachWord: eachWord)
        let written = try Data(contentsOf: file)
        #expect(written == command, "the bytes of transcript export")
        #expect(String(decoding: written, as: UTF8.self) == expected)
        #expect(model.exportStep == nil && model.alert == nil)
        await model.close()
    }

    /// A Cancel writes no file: after it and a later export, the folder has only one new file.
    @Test func aCancelWritesNoFile() async throws {
        let (model, _, _) = try await window()
        let other = folder.url.appending(path: "other.srt")
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: folder.url.path))
        model.run(.exportTranscript)
        try #require(panel.calls.first).answer(nil)
        model.run(.exportTranscript)
        try #require(panel.calls.count == 2, "the second panel showed")
        try #require(panel.calls.last).answer(TranscriptTarget(url: other, form: Self.srt, transcript: 1))
        await until("the file is written") { FileManager.default.fileExists(atPath: other.path) }
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: folder.url.path))
        #expect(after.subtracting(before) == ["other.srt"], "a Cancel writes no file")
        await model.close()
    }

    /// The replace renames a new file over the old one, so a failed write cannot cut the old file:
    /// a hard link to the old file keeps its bytes. The file then holds the whole transcript.
    @Test func aReplaceLeavesTheOldFileWhole() async throws {
        let (model, _, _) = try await window()
        let file = folder.url.appending(path: "chosen.srt")
        let link = folder.url.appending(path: "link.srt")
        let old = Data("old subtitles\n".utf8)
        try old.write(to: file)
        try FileManager.default.linkItem(at: file, to: link)
        model.run(.exportTranscript)
        try #require(panel.calls.first).answer(TranscriptTarget(url: file, form: Self.srt, transcript: 1))
        await until("the file is replaced") { (try? Data(contentsOf: file)) != old }
        #expect((try Data(contentsOf: link)) == old, "the old file is never written in place")
        #expect(
            String(decoding: try Data(contentsOf: file), as: UTF8.self)
                == "1\n00:00:00,010 --> 00:00:00,120\none two\n",
            "the new file is not the transcript")
        await model.close()
    }

    /// A failed write shows the move alert with the errno, and writes no file.
    @Test func aFailedWriteShowsTheAlert() async throws {
        let (model, _, _) = try await window()
        let file = folder.url.appending(path: "gone/chosen.srt")
        model.run(.exportTranscript)
        try #require(panel.calls.first).answer(TranscriptTarget(url: file, form: Self.srt, transcript: 1))
        await until("the alert shows") { model.alert != nil }
        #expect(model.alert == .transcriptExport(.write(.moveFailed(ENOENT))))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await model.close()
    }
}
