import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The end of a selection export (right-edits criteria C17 and C18, decision 0019). The session has one
/// clip of 480,000 frames, and the in and out points can go past its end.
extension ExportWindowTests {
    /// C17, Export Selection.
    @Test func aSelectionPastTheEndExportsToTheSessionEnd() async throws {
        let (model, studio, _) = try await window()
        model.timeline.marks = Marks(inPoint: 0, outPoint: 960_000, tracks: ["t1"])

        let source = try #require(model.source(of: .selection, in: studio))

        #expect(source.range == 0..<480_000)
        #expect(source.tracks == ["t1"])
        await model.close()
    }

    /// C17, Export Chapters: a chapter after the audio is not in the file.
    @Test func chaptersOfASelectionPastTheEndStopAtTheSessionEnd() async throws {
        let file = folder.url.appending(path: "chosen.json")
        let calls = chaptersPanel(file)
        let (model, studio, _) = try await window()
        try addChapter(at: 240_000, studio)
        try addChapter(at: 600_000, studio)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 960_000, tracks: ["t1"])

        model.exportChapters()
        await until("the file is written") { FileManager.default.fileExists(atPath: file.path) }

        #expect(try startTimes(file) == [5])
        #expect(calls.withLock { $0 }.map(\.1) == [L10n.panelChaptersMarks.text], "the range is the selection")
        await model.close()
    }

    /// C17, Export Stems. The missing file stops the export at the media question, which holds the source.
    @Test func stemsOfASelectionPastTheEndStopAtTheSessionEnd() async throws {
        let (model, _, _) = try await window(audio: false)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 960_000, tracks: ["t1"])

        await model.exportStems()

        guard case .asking(let source, _, .stems) = model.exportStep else {
            Issue.record("No question: \(String(describing: model.exportStep))")
            return
        }
        #expect(source.range == 0..<480_000)
        model.answerExportQuestion(export: false)
        await model.close()
    }

    /// C18. One frame of audio in the range keeps both items on. With none, Export Chapters takes the
    /// whole session, as with no selection.
    @Test func aSelectionAfterTheEndTurnsTheExportsOff() async throws {
        let (model, studio, _) = try await window()
        try addChapter(at: 240_000, studio)
        model.timeline.marks = Marks(inPoint: 479_999, outPoint: 960_000, tracks: ["t1"])
        #expect(model.isOn(.exportSelection) && model.isOn(.exportStems), "the last frame is in the range")
        #expect(!model.isOn(.exportChapters), "the range has no chapter")

        model.timeline.marks = Marks(inPoint: 480_000, outPoint: 960_000, tracks: ["t1"])

        #expect(!model.isOn(.exportSelection), "Export Selection has no audio")
        #expect(!model.isOn(.exportStems), "Export Stems has no audio")
        #expect(model.isOn(.exportChapters), "the whole session has a chapter")
        await model.close()
    }
}
