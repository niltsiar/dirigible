import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// Tools > Transcribe... (decision 0065, C20, U21): the values of the sheet.
struct TranscribeSheetTests {
    static let host = TranscribeDraft.Choice(id: "t1", name: "Host", words: 0)
    static let guest = TranscribeDraft.Choice(id: "t2", name: "Guest", words: 0)

    static func draft(
        _ tracks: [TranscribeDraft.Choice] = [host, guest], selected: TrackID? = "t2",
        onDisk: Set<WhisperModel> = [.base, .smallQ51]
    ) throws -> TranscribeDraft {
        try #require(TranscribeDraft(tracks: tracks, selected: selected, onDisk: onDisk, language: .automatic))
    }

    /// C20, C-6: a track with words makes the button "Replace" and the note counts the words of
    /// that track; the pick of another track with no word makes it "Transcribe" again.
    @Test func wordsOnTheTrackShowReplaceAndTheCount() throws {
        let spoken = TranscribeDraft.Choice(id: "t1", name: "Host", words: 42)
        var draft = try Self.draft([spoken, Self.guest], selected: "t1")
        #expect(draft.buttonTitle == .sheetTranscribeReplace && draft.words == 42)
        draft.target = .one("t2")
        #expect(draft.buttonTitle == .sheetTranscribeStart && draft.words == 0)
        draft.target = .one("t1")
        draft.model = .catalog(.smallQ51)
        #expect(draft.buttonTitle == .sheetTranscribeReplace, "both models are on disk")
        let download = try Self.draft([spoken], selected: "t1", onDisk: [.base])
        var other = download
        other.model = .catalog(.smallQ51)
        #expect(download.buttonTitle == .sheetTranscribeReplace && other.buttonTitle == .sheetTranscribeDownload)
    }
}
