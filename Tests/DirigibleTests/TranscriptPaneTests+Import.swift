import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// File > Import Transcript and the empty state of the Transcript tab (criteria P2 and P6).
extension TranscriptPaneTests {
    /// A Whisper JSON file with the words `spoken` at the given seconds.
    func transcriptFile(_ words: [(Double, Double, String)], name: String = "episode.json") throws -> URL {
        let json =
            #"{"words":["#
            + words.map { #"{"word":" \#($0.2)","start":\#($0.0),"end":\#($0.1)}"# }.joined(separator: ",") + "]}"
        let url = folder.url.appending(path: name)
        try Data(json.utf8).write(to: url)
        return url
    }

    func finishImport(_ model: SessionWindow) async {
        await model.importJob?.task?.value
    }

    /// P6: the import is one edit and one undo step.
    @Test func importIsOneUndoStep() async throws {
        let (model, studio, _, _) = try await open(try await package(spoken: false))
        #expect(studio.session.transcriptNames.isEmpty && !studio.canUndo)
        let file = try transcriptFile([(1, 1.5, "Hello"), (1.5, 2, "there"), (6, 6.5, "Second")])
        model.importTranscript(from: file, track: "t1")
        #expect(model.importJob != nil, "the import is a job from the panel answer")
        #expect(!model.isOn(.importTranscript), "the item is off during the job")
        await finishImport(model)
        #expect(studio.session.words().map(\.text) == ["Hello", "there", "Second"])
        var steps = 0
        while studio.canUndo {
            model.undo()
            steps += 1
        }
        #expect(steps == 1, "one undo step")
        #expect(studio.session.transcriptNames.isEmpty)
        await model.close()
    }

    /// C12 of run transcript-json: the banner says that the names of two speakers are lost. With a word after the end
    /// of the clip, that problem is the first line, and the names are the second. One speaker gives no banner.
    @Test func anImportReportsTheSpeakers() async throws {
        let (model, _, _, _) = try await open(try await package(spoken: false))
        func banner(_ segments: [(speaker: String, start: Int, body: String)]) async throws -> WindowBanner? {
            let rows = segments.map {
                #"{"speaker":"\#($0.speaker)","startTime":\#($0.start),"endTime":\#($0.start + 1),"body":"\#($0.body)"}"#
            }
            let url = folder.url.appending(path: "episode.json")
            try Data(#"{"version":"1.0.0","segments":[\#(rows.joined(separator: ","))]}"#.utf8).write(to: url)
            model.importTranscript(from: url, track: "t1")
            await finishImport(model)
            #expect(model.alert == nil, "the file imports")
            return ChromeState(model: model).shown.banners.first { $0.key.hasPrefix("transcriptImported") }
        }

        let two = try await banner([("Ana", 1, "Hello"), ("Luis", 6, "Yes")])
        #expect(two?.text == L10n.bannerTranscriptSpeakers.text)
        #expect(two?.detail == nil)

        let late = try await banner([("Ana", 1, "Hello"), ("Luis", 6, "Yes"), ("Ana", 25, "Late")])
        #expect(late?.text == L10n.bannerTranscriptSkippedOne.text)
        #expect(late?.detail == L10n.bannerTranscriptSpeakers.text)

        let one = try await banner([("Ana", 1, "Hello"), ("Ana", 6, "Yes")])
        #expect(one?.text == L10n.transcriptImported.text, "one speaker: only the end of the import")
        await model.close()
    }

    /// H5 of run release-10-hardening: the alert of a file in another encoding is not the one of a text that is no
    /// transcript, and neither file changes the session.
    @Test func aFileThatIsNotUTF8SaysSo() async throws {
        let (model, studio, _, _) = try await open(try await package(spoken: false))
        let before = studio.session
        let latin = try #require("1\n00:00:01,000 --> 00:00:02,000\nOlé".data(using: .windowsCP1252))
        let files: [(name: String, data: Data, alert: L10n)] = [
            ("latin.srt", latin, .alertTranscriptEncoding),
            ("notes.txt", Data("not a transcript".utf8), .alertTranscriptBadFile),
        ]
        for file in files {
            let url = folder.url.appending(path: file.name)
            try file.data.write(to: url)
            model.importTranscript(from: url, track: "t1")
            await finishImport(model)
            #expect(model.alert == .transcriptImport(file.alert.format(file.name)), "\(file.name)")
            model.alert = nil
        }
        let isUnchanged = studio.session == before && !studio.canUndo
        #expect(isUnchanged, "no file changes the session")
        await model.close()
    }

    enum ImportedFile: CaseIterable {
        case clean, twoSpeakers, wordLeftOut

        /// The segments of a Podcasting 2.0 file. The clip ends at 20 s.
        var segments: [(speaker: String, start: Int)] {
            switch self {
            case .clean: [("Ana", 1), ("Ana", 6)]
            case .twoSpeakers: [("Ana", 1), ("Luis", 6)]
            case .wordLeftOut: [("Ana", 1), ("Ana", 25)]
            }
        }

        var line: L10n {
            switch self {
            case .clean: .transcriptImported
            case .twoSpeakers: .bannerTranscriptSpeakers
            case .wordLeftOut: .bannerTranscriptSkippedOne
            }
        }
    }

    /// The banner of an import is a warning only for a word that was left out. A clean import with the tab in
    /// view has no banner, and VoiceOver reads its line.
    @Test(arguments: ImportedFile.allCases, [false, true])
    func anImportSaysThatItIsDone(_ file: ImportedFile, inView: Bool) async throws {
        let (model, _, _, _) = try await open(try await package(spoken: false))
        if inView { model.showTranscript() }
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        let rows = file.segments.map {
            #"{"speaker":"\#($0.speaker)","startTime":\#($0.start),"endTime":\#($0.start + 1),"body":"Yes"}"#
        }
        let url = folder.url.appending(path: "episode.json")
        try Data(#"{"version":"1.0.0","segments":[\#(rows.joined(separator: ","))]}"#.utf8).write(to: url)

        model.importTranscript(from: url, track: "t1")
        await finishImport(model)
        await until("the window shows the banners") {
            model.shown.banners == ChromeState(model: model).shown.banners
        }

        #expect(model.alert == nil, "the file imports")
        let banners = model.shown.banners.filter { $0.key.hasPrefix("transcriptImported") }
        let shows = file != .clean || !inView
        #expect(banners.map(\.text) == (shows ? [file.line.text] : []))
        let kind: WindowBanner.Kind = file == .wordLeftOut ? .warning : .info
        #expect(banners.map(\.kind) == (shows ? [kind] : []))
        #expect(heard == [file.line.text])
        await model.close()
    }
}
