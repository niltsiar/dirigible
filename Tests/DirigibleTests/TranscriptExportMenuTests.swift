import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore
@testable import DirigibleMCP

/// File > Export Transcript (run 2026-10-22-take-sync, C16) on a real session window of 10 s. The
/// save panel is a stub that keeps its answer until the test gives it, as the panel waits for Save.
/// The file of the command is the one that `TranscriptExportWork` writes with the CLI spelling: the
/// render and the write of `dirigible transcript export`, after `Session(contentsOf:)` of the package.
@Suite(.serialized) @MainActor struct TranscriptExportMenuTests {
    /// One call of the save panel: the default name, the transcripts, their tracks, and its answer.
    struct PanelCall {
        let name: String
        let transcripts: [String]
        let tracks: TranscriptTracks?
        let answer: @MainActor (TranscriptTarget?) -> Void
    }

    @MainActor final class Panel {
        var calls: [PanelCall] = []
        var chapterAnswers: [@MainActor (ChaptersTarget?) -> Void] = []
    }

    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let panel = Panel()

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        let panel = panel
        app.chooseTranscriptExport = { _, name, transcripts, tracks, done in
            panel.calls.append(
                PanelCall(
                    name: name, transcripts: transcripts.map { "\($0.id.number) \($0.name)" }, tracks: tracks,
                    answer: done))
        }
        app.chooseChaptersExport = { _, _, _, done in panel.chapterAnswers.append(done) }
    }

    /// The Whisper words of the transcript `Host` (0.01 s to 0.02 s) and `Guest` (5.01 s to 5.5 s).
    static let host = #"{"words":[{"word":"one","start":0.01,"end":0.02},{"word":"two","start":0.11,"end":0.12}]}"#
    static let guest = #"{"words":[{"word":"guest","start":5.01,"end":5.5}]}"#
    static let srt = TranscriptForm.subtitles(.srt, eachWord: false)

    /// A window of a package with `Host` on track `t1`, and `Guest` on track `t2` when `guest` is true. Each track has
    /// a clip of 10 s on its own file.
    func window(guest: Bool = false) async throws -> (SessionWindow, Studio, URL) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 10, audio: true)
        var session = try Session(contentsOf: package)
        try session.importTranscript(TranscriptFile(data: Data(Self.host.utf8)), name: "Host", track: "t1", at: 0)
        if guest {
            try writeClip("f2.wav", Array(repeating: 0, count: 480_000), in: package)
            try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 480_000))
            try session.addTrack("t2", name: "T2", layout: .mono)
            try session.place(Clip(id: "c2", file: "f2", start: 0, offset: 0, length: 480_000), on: "t2")
            try session.importTranscript(TranscriptFile(data: Data(Self.guest.utf8)), name: "Guest", track: "t2", at: 0)
        }
        try session.write(to: package)
        let model = await app.open(package)
        let studio = try #require(await model.opened() ? model.studio : nil)
        return (model, studio, package)
    }

    /// The file of `dirigible transcript export <package> --out <out>` with the options of the arguments.
    func commandFile(_ package: URL, _ out: String, transcript: Int?, eachWord: Bool, speakers: Bool) throws -> Data {
        let url = folder.url.appending(path: out)
        let work = try TranscriptExportWork(
            out: url.path, transcript: transcript, eachWord: eachWord, speakers: speakers, replace: false,
            spelling: .cli)
        _ = try work.run(package, path: package.path)
        return try Data(contentsOf: url)
    }

    /// C16, the first test. An edit inserts 1 s at 0 while the panel shows: the file has the
    /// session of the Save click. Control: the session of the panel open gives the old times. Each
    /// answer of the panel gives the file of the command with the same choice.
    @Test(
        arguments: [
            (TranscriptForm.subtitles(.srt, eachWord: false), 1, false, "1\n00:00:01,010 --> 00:00:01,120\none two\n"),
            (
                .subtitles(.srt, eachWord: true), 1, false,
                "1\n00:00:01,010 --> 00:00:01,020\none\n\n2\n00:00:01,110 --> 00:00:01,120\ntwo\n"
            ),
            (.text, 1, false, "one two\n"),
            (
                .subtitles(.srt, eachWord: false), nil, true,
                "1\n00:00:01,010 --> 00:00:01,120\nT1: one two\n\n2\n00:00:06,010 --> 00:00:06,500\nT2: guest\n"
            ),
            (
                .subtitles(.srt, eachWord: false), nil, false,
                "1\n00:00:01,010 --> 00:00:01,120\none two\n\n2\n00:00:06,010 --> 00:00:06,500\nguest\n"
            ),
            (.text, nil, true, "T1: one two\n\nT2: guest\n"),
            (
                .subtitles(.json, eachWord: false), nil, true,
                """
                {"version":"1.0.0","segments":[
                {"body":"one two","endTime":1.12,"speaker":"T1","startTime":1.01},
                {"body":"guest","endTime":6.5,"speaker":"T2","startTime":6.01}
                ]}

                """
            ),
            (
                .subtitles(.json, eachWord: true), 1, false,
                """
                {"version":"1.0.0","segments":[
                {"body":"one","endTime":1.02,"startTime":1.01},
                {"body":"two","endTime":1.12,"startTime":1.11}
                ]}

                """
            ),
        ] as [(TranscriptForm, Int?, Bool, String)])
    func theMenuWritesTheFileOfTheCommand(
        form: TranscriptForm, transcript: Int?, speakers: Bool, expected: String
    ) async throws {
        let (model, studio, package) = try await window(guest: true)
        let file = folder.url.appending(path: "chosen.\(form.pathExtension)")
        model.run(.exportTranscript)
        let call = try #require(panel.calls.first, "the panel showed")
        #expect(call.name == "timeline" && call.transcripts == ["1 Host", "2 Guest"])
        #expect(call.tracks == TranscriptTracks(heard: 2, speakers: ["T1", "T2"], unheard: 0))
        let agent = AgentName(title: "Claude Code", clientName: "claude-code")
        try studio.edit(ripple: true, agent: agent) { session throws(SessionError) in
            try session.rippleInsert(48_000, at: 0, on: ["t1", "t2"], naming: [])
        }
        call.answer(TranscriptTarget(url: file, form: form, transcript: transcript, speakers: speakers))
        await until("the file is written") { FileManager.default.fileExists(atPath: file.path) }
        await studio.serialized {}
        let eachWord = if case .subtitles(_, eachWord: true) = form { true } else { false }
        let command = try commandFile(
            package, "command.\(form.pathExtension)", transcript: transcript, eachWord: eachWord, speakers: speakers)
        let written = try Data(contentsOf: file)
        #expect(written == command, "the bytes of transcript export")
        #expect(String(decoding: written, as: UTF8.self) == expected)
        #expect(model.exportStep == nil && model.alert == nil)
        await model.close()
    }

    /// The panel starts at all transcripts with the names. One transcript has no names, and all transcripts gives the
    /// box back as the user left it.
    @Test(arguments: [true, false]) func theChoiceOfThePanel(box: Bool) {
        let choice = TranscriptChoice(transcript: nil)
        #expect(choice.speakers)
        choice.speakers = box

        choice.transcript = 2
        #expect(!choice.speakers)
        choice.transcript = nil
        #expect(choice.speakers == box)
    }

    /// C14 of run transcript-json: the JSON choice gives the JSON form, and the `.json` extension of the name.
    @Test(arguments: [false, true]) func theFormOfJSON(eachWord: Bool) {
        let choice = TranscriptChoice(transcript: nil)
        choice.format = .json
        choice.eachWord = eachWord

        #expect(choice.form == .subtitles(.json, eachWord: eachWord))
        #expect(choice.contentType == .json)
    }

    /// The panel counts the tracks that a file of all transcripts leaves out.
    @Test(
        arguments: [
            (2, 0, nil), (1, 1, ExportNote(key: .panelExportNoteOne, count: 1)),
            (1, 2, ExportNote(key: .panelExportNoteMany, count: 2)),
            (0, 2, ExportNote(key: .errorTranscriptUnheard, count: 2)), (0, 0, nil),
        ] as [(Int, Int, ExportNote?)])
    func theNoteOfThePanel(heard: Int, unheard: Int, note: ExportNote?) {
        #expect(transcriptNote(TranscriptTracks(heard: heard, speakers: [], unheard: unheard)) == note)
    }

    /// The panel shows the name that the user typed with no Return.
    @Test func thePanelShowsTheTypedName() async throws {
        let (model, _, _) = try await window(guest: true)
        model.drafts["t1"] = "Ana"

        model.run(.exportTranscript)

        let call = try #require(panel.calls.first, "the panel showed")
        #expect(call.tracks?.speakers == ["Ana", "T2"])
        call.answer(nil)
        await model.close()
    }

    /// A transcript with no word on the timeline gives the alert and no panel.
    @Test func aSessionWithNoShownWordOpensNoPanel() async throws {
        let (model, studio, _) = try await window()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.clear(0..<48_000, on: ["t1"])
        }

        model.run(.exportTranscript)

        #expect(panel.calls.isEmpty && model.exportStep == nil)
        #expect(model.alert == .transcriptExport(.cues(.noCue)))
        await model.close()
    }

    /// A Cancel writes no file: after it and a later export, the folder has only one new file.
    @Test func aCancelWritesNoFile() async throws {
        let (model, _, _) = try await window()
        let other = folder.url.appending(path: "other.srt")
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: folder.url.path))
        model.run(.exportTranscript)
        let first = try #require(panel.calls.first)
        #expect(first.transcripts == ["1 Host"] && first.tracks == nil)
        first.answer(nil)
        model.run(.exportTranscript)
        try #require(panel.calls.count == 2, "the second panel showed")
        try #require(panel.calls.last).answer(
            TranscriptTarget(url: other, form: Self.srt, transcript: 1, speakers: false))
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
        try #require(panel.calls.first).answer(
            TranscriptTarget(url: file, form: Self.srt, transcript: 1, speakers: false))
        await until("the file is replaced") { (try? Data(contentsOf: file)) != old }
        #expect((try Data(contentsOf: link)) == old, "the old file is never written in place")
        #expect(
            String(decoding: try Data(contentsOf: file), as: UTF8.self)
                == "1\n00:00:00,010 --> 00:00:00,120\none two\n",
            "the new file is not the transcript")
        await model.close()
    }

    /// C3 of run ui-polish-release-10: a done export shows its file, and a warning when it leaves something
    /// out, also after an edit under the panel. A cancel of the next export keeps both rows, and its Save removes
    /// both. A write that ends after a later clear shows no row.
    @Test(arguments: [TimelineCommand.exportTranscript, .exportChapters])
    func aDoneExportShowsTheFile(command: TimelineCommand) async throws {
        let (model, studio, _) = try await window()
        // The word "no" has no length, so an SRT of each word leaves it out.
        let words = #"{"words":[{"word":"no","start":1,"end":1},{"word":"yes","start":2,"end":2.5}]}"#
        let transcript = try TranscriptFile(data: Data(words.utf8))
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMarker(Marker(id: "a", name: "A", position: 0, kind: .chapter))
            try session.setMarker(Marker(id: "b", name: "B", position: 0, kind: .chapter))
            try session.importTranscript(transcript, name: "Zero", track: "t1", at: 0)
        }
        func export(to file: URL?) throws {
            model.run(command)
            if let file {
                try studio.edit(ripple: false) { session throws(SessionError) in
                    try session.setMarker(
                        Marker(id: "m", name: file.lastPathComponent, position: 48_000, kind: .marker))
                }
            }
            if command == .exportTranscript {
                try #require(panel.calls.last).answer(
                    file.map {
                        TranscriptTarget(
                            url: $0, form: .subtitles(.srt, eachWord: true), transcript: nil, speakers: false)
                    })
            } else {
                let answer = try #require(panel.chapterAnswers.last)
                answer(file.map { ChaptersTarget(url: $0, confirmed: nil) })
            }
        }
        let fileExtension = command == .exportTranscript ? "srt" : "json"
        let first = folder.url.appending(path: "first.\(fileExtension)")
        let done = WindowBanner.exportReport(nil, file: first.lastPathComponent, url: first)
        let warning =
            command == .exportTranscript
            ? WindowBanner.transcriptLeftOut(count: 1, file: first.lastPathComponent)
            : .chaptersDropped(["B"], file: first.lastPathComponent)

        try export(to: first)
        await until("the two rows show") {
            model.shown.banners.contains(done) && model.shown.banners.contains(warning)
        }
        try export(to: nil)
        #expect(model.exportReport != nil, "a cancel keeps the row of the file")
        #expect(model.transcriptLeftOut != nil || model.chapterWarnings != nil, "a cancel keeps the warning")

        let second = folder.url.appending(path: "second.\(fileExtension)")
        try export(to: second)
        #expect(model.exportReport == nil, "the Save removes the row of the file")
        #expect(model.transcriptLeftOut == nil && model.chapterWarnings == nil, "the Save removes the warning")
        await until("the next row shows") {
            model.shown.banners.contains(.exportReport(nil, file: second.lastPathComponent, url: second))
        }

        let late = folder.url.appending(path: "late.\(fileExtension)")
        try export(to: late)
        // The task of the Save has not started, so its write ends after this clear.
        model.clearExportBanners()
        await until("the late file is written") { FileManager.default.fileExists(atPath: late.path) }
        // The result of the late write reaches the main actor before the result of this one.
        try await studio.exportChapters(
            studio.session, in: 0..<48_000, to: folder.url.appending(path: "after.json"), form: .json,
            replacingImages: false)
        #expect(model.exportReport == nil, "the row of the late file shows")
        #expect(model.transcriptLeftOut == nil && model.chapterWarnings == nil, "the late warning shows")
        await model.close()
    }

    /// A failed write shows the move alert with the errno, and writes no file.
    @Test func aFailedWriteShowsTheAlert() async throws {
        let (model, _, _) = try await window()
        let file = folder.url.appending(path: "gone/chosen.srt")
        model.run(.exportTranscript)
        try #require(panel.calls.first).answer(
            TranscriptTarget(url: file, form: Self.srt, transcript: 1, speakers: false))
        await until("the alert shows") { model.alert != nil }
        #expect(model.alert == .transcriptExport(.write(.moveFailed(ENOENT))))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await model.close()
    }
}
