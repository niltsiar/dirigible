import AppKit
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// The sheet of a model file of the user (decision 0065 D8, code gate 1 items 7, 8, 12, and 14):
    /// the kept file of each language choice, the language lock after a dropped record, the height
    /// of the sheet, the text of a file that changed in the check, and the window of the open panel.
    extension TranscribeWindowTests {
        static let englishOnly = WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: false)

        /// A helper that passes the file "abc" as multilingual and any other file as English only.
        static func byContent(_ folder: URL) throws -> URL {
            try stub(
                "h=$(shasum -a 256 \"$3\" | cut -d' ' -f1); m=no; [ \"$h\" = \(abc) ] && m=yes; "
                    + "echo \"sha256=$h audio_layers=4 text_layers=4 n_mels=80 multilingual=$m\"",
                in: folder)
        }

        /// The sheet on t2 with `language`: Choose Model File... with `file`, and Transcribe after the pass.
        func pickAndStart(_ window: FileWindow, _ picks: Picks, file: URL, language: WhisperLanguage) async throws {
            window.defaults.set(TranscribeLanguages.stored(language), forKey: TranscribeDraft.languageKey)
            picks.urls = [file]
            window.model.timeline.selection = .range(Marks(tracks: ["t2"]))
            _ = try sheet(window)
            window.model.selectModel(.choose)
            await until("the check passes") { window.model.transcribe.draft?.model == .file }
            window.model.startTranscribe(try #require(window.model.transcribe.draft))
            await window.model.transcribe.task?.value
            await until("the file is kept") { window.kept(for: language)?.path == file.path }
        }

        /// Item 7: a language choice opens on the file that it last passed with. Spanish passes with
        /// the multilingual file A, English with the English-only file B; a new Spanish sheet shows A
        /// with the language pop-up on.
        @Test(.tags(.goodTest)) func aLanguageChoiceOpensOnTheFileThatItLastPassedWith() async throws {
            let picks = Picks([])
            let window = try await openFile({ try Self.byContent($0) }, picks: picks)
            let english = window.folder.appending(path: "english.bin")
            try Data("only english".utf8).write(to: english)
            try await pickAndStart(window, picks, file: window.file, language: .code("es"))
            try await pickAndStart(window, picks, file: english, language: .code("en"))

            window.defaults.set("es", forKey: TranscribeDraft.languageKey)
            let spanish = try sheet(window)

            #expect(spanish.kept?.path == window.file.path && spanish.model == .file)
            #expect(spanish.language == .code("es") && !spanish.languageLocked)
            await window.model.close()
        }

        /// Item 7: a kept English-only file locks the language; when the sheet open finds the file
        /// changed and drops its record, the lock goes and the language comes back.
        @Test func aDroppedRecordReleasesTheLanguageLock() async throws {
            let window = try await openFile({ try Self.passing($0, ran: $0.appending(path: "ran")) }, picks: Picks([]))
            KeptModelFile(
                url: window.file, status: FileStatus(byteCount: 9, modified: Date(timeIntervalSinceNow: -3_600)),
                passed: PassedModelFile(sha256: String(repeating: "b", count: 64), facts: Self.englishOnly)
            ).store(for: .code("es"), in: window.defaults)
            TranscribeModelMemory.remember(.file, for: .code("es"), in: window.defaults)

            let opened = try sheet(window)
            #expect(opened.model == .file && opened.languageLocked && opened.language == .code("en"))
            await window.model.transcribe.keptTask?.value

            let after = try #require(window.model.transcribe.draft)
            #expect(after.kept?.passed == nil && after.model == .file)
            #expect(after.language == .code("es") && !after.languageLocked)
            await window.model.close()
        }

        @MainActor final class Panel {
            var opened = 0
            var gone = 0
            /// An open panel that stays until its calling task is cancelled.
            func pick(_: NSWindow?) async -> URL? {
                opened += 1
                try? await Task.sleep(for: .seconds(30))
                gone += 1
                return nil
            }
        }

        enum PanelStart: CaseIterable { case chooseModelFile, locate }
        enum PanelEnd: CaseIterable { case cancelSheet, closeWindow }

        /// Code gate 2 item 3: each open panel of the model file flow (Choose Model File..., and
        /// Locate... or Choose Model File... of a job alert) closes when the sheet or the window closes.
        @Test(arguments: PanelStart.allCases, PanelEnd.allCases)
        func eachOpenPanelClosesWithItsSheetOrWindow(start: PanelStart, end: PanelEnd) async throws {
            let window = try await openFile({ $0 }, picks: Picks([]))
            let panel = Panel()
            window.model.transcribe.pickModelFile = { await panel.pick($0) }
            let draft = try sheet(window)
            switch start {
            case .chooseModelFile: window.model.selectModel(.choose)
            case .locate: window.model.startWithPickedFile(try #require(draft.request))
            }
            await until("the panel opens") { panel.opened == 1 }

            switch end {
            case .cancelSheet: window.model.cancelTranscribeSheet()
            case .closeWindow: await window.model.close()
            }

            await until("the panel closes") { panel.gone == 1 }
            if end == .cancelSheet { await window.model.close() }
        }

        /// Code gate 2 item 6, sibling: a choice with no kept file lists no file, and a selected file
        /// entry gives way to the model of the language.
        @Test(arguments: [ModelEntry.catalog(.base), .file])
        func aLanguageChangeToAChoiceWithNoKeptFileDropsTheFileEntry(entry: ModelEntry) async throws {
            let window = try await openFile({ $0 }, picks: Picks([]))
            try keepFile(window.file, for: .code("es"), in: window)
            _ = try sheet(window)
            window.model.selectModel(entry)

            window.model.selectLanguage(.code("de"))

            let draft = try #require(window.model.transcribe.draft)
            #expect(draft.kept == nil && !draft.entries.contains(.file) && !draft.keptMissing)
            #expect(draft.model == .catalog(.base) && draft.language == .code("de") && draft.request != nil)
            await window.model.close()
        }
    }
#endif
