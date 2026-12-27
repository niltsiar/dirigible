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
}
