import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The model file of the user in the Transcribe sheet (decision 0065 D8, C17 to C19, C26): the
/// pop-up entries, the kept file, the check line, the model memory, and the English-only rule.
extension TranscribeSheetTests {
    static let medium = WhisperModelFacts(audioLayers: 24, textLayers: 24, melCount: 80, isMultilingual: true)
    static let englishOnly = WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: false)

    static func kept(_ facts: WhisperModelFacts = medium, bytes: Int = 1_533_774_781) -> KeptModelFile {
        KeptModelFile(
            url: URL(fileURLWithPath: "/Models/ggml-medium.bin"),
            status: FileStatus(byteCount: bytes, modified: Date(timeIntervalSince1970: 1_000)),
            passed: PassedModelFile(sha256: String(repeating: "a", count: 64), facts: facts))
    }

    static func sheet(
        _ language: WhisperLanguage, kept: KeptModelFile? = nil, remembered: ModelEntry? = nil, words: Int = 0
    ) throws -> TranscribeDraft {
        try #require(
            TranscribeDraft(
                tracks: [TranscribeDraft.Choice(id: "t1", name: "Host", words: words)], selected: nil,
                onDisk: [.base, .smallQ51], language: language, kept: kept,
                remembered: remembered))
    }

    /// C17: the live panel takes any file, one file, and no folder.
    @MainActor @Test func theModelPanelTakesAnyFile() {
        let panel = TranscribeState.modelPanel()
        #expect(panel.allowedContentTypes.isEmpty)
        #expect(panel.canChooseFiles && !panel.canChooseDirectories && !panel.allowsMultipleSelection)
    }

    /// C19: the memory is per language choice, Automatic as one choice. (c) an English job with
    /// the kept file, then a Spanish sheet: More Accurate; (d) an Automatic job with Most Accurate:
    /// an Automatic sheet starts there and an English sheet at Standard.
    @Test func theMemoryIsPerLanguageChoice() throws {
        let preferences = TemporaryDefaults()
        let defaults = preferences.defaults
        let turbo = try #require(WhisperModel(rawValue: "large-v3-turbo-q5_0"))
        var english = try Self.sheet(.code("en"), kept: Self.kept(), remembered: nil)
        english.select(.file)
        english.remember(in: defaults)
        var automatic = try Self.sheet(.automatic)
        automatic.select(.catalog(turbo))
        automatic.remember(in: defaults)

        func first(_ language: WhisperLanguage) throws -> ModelEntry {
            try Self.sheet(
                language, kept: Self.kept(), remembered: TranscribeModelMemory.entry(for: language, in: defaults)
            ).model
        }
        #expect(try first(.code("es")) == .catalog(.smallQ51))
        #expect(try first(.code("en")) == .file)
        #expect(try first(.automatic) == .catalog(turbo))
        #expect(try first(.code("de")) == .catalog(.base))
    }

    /// C26: an English-only file sets English and locks the pop-up; another entry gives back the
    /// language before. (d) a multilingual file leaves the pop-up on and unchanged.
    @Test(arguments: [WhisperLanguage.code("es"), .automatic])
    func anEnglishOnlyFileLocksTheLanguage(language: WhisperLanguage) throws {
        var draft = try Self.sheet(language, kept: Self.kept(Self.englishOnly))
        draft.select(.file)
        #expect(draft.language == .code("en") && draft.languageLocked)
        draft.select(.catalog(.base))
        #expect(draft.language == language && !draft.languageLocked)

        var multilingual = try Self.sheet(language, kept: Self.kept())
        multilingual.select(.file)
        #expect(multilingual.language == language && !multilingual.languageLocked)
    }

    /// Item 9: a moved file names the file in the Locate... alert; another read error keeps the
    /// error number.
    @Test func aMovedFileNamesTheFileInTheLocateAlert() throws {
        let draft = try Self.sheet(.code("en"), kept: Self.kept(), remembered: .file)
        let request = try #require(draft.request)
        func alert(_ code: Int32) -> WindowAlert {
            WindowAlert.transcribe(.transcription(.modelFile(.unreadable(errno: code))), request)
        }
        #expect(alert(ENOENT).text(session: nil) == L10n.errorTranscribeFileMissing.format("ggml-medium.bin"))
        let denied = StudioError.transcription(.modelFile(.unreadable(errno: EACCES)))
        #expect(alert(EACCES).text(session: nil) == L10n.message(for: denied))
    }
}
