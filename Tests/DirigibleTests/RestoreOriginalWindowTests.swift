import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Restore Original Audio in the session window (decision 0057 D6, criterion C6). Track t1
/// has the clip R (+5 dB, 3 s) on "f NR", a 12 dB noise render of f from frame 100 000 with 1 dB
/// added; track t2 has the clip P (3 s) on the plain file g. No WAV is on the disk: a restore reads
/// no audio.
@Suite(.serialized) @MainActor struct RestoreOriginalWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The writes run off the main actor.
    @concurrent nonisolated static func renderedPackage(in folder: URL) async throws -> URL {
        let url = folder.appending(path: "rendered.dirigible")
        try Session.create(at: url, sampleRate: 48_000)
        var session = Session(sampleRate: 48_000)
        let origin = RenderOrigin(
            source: "f", offset: 100_000, treatment: Treatment(.noise(.standard)), addedGain: Gain(dB: 1)!)
        for file in [
            AudioFile(id: "f", path: "f.wav", layout: .mono, length: 1_000_000),
            AudioFile(id: "g", path: "g.wav", layout: .mono, length: 1_000_000),
            AudioFile(id: "f NR", path: "Clips/f NR.wav", layout: .mono, length: 500_000, origin: origin),
        ] {
            try session.addFile(file)
        }
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.place(
            Clip(id: "R", file: "f NR", start: 0, offset: 10_000, length: 144_000, gain: Gain(dB: 5)!), on: "t1")
        try session.place(Clip(id: "P", file: "g", start: 0, offset: 0, length: 144_000), on: "t2")
        try session.write(to: url)
        return url
    }

    func open() async throws -> (SessionWindow, Studio) {
        let (model, studio, _, _) = try await openLanes(app, try await Self.renderedPackage(in: folder.url))
        return (model, studio)
    }

    /// C6: the rendered clip moves to its root at the frame that it played, with the added gain
    /// taken off; the plain clip stays. One undo entry: one Undo puts back the rendered file, and
    /// no older entry is left. Redo restores again.
    @Test func restoreMovesTheSelection() async throws {
        let (model, studio) = try await open()
        let before = studio.session
        model.timeline.selection = set("R", "P")

        model.run(.restoreOriginal)

        #expect(
            studio.session.clip("R")?.clip
                == Clip(id: "R", file: "f", start: 0, offset: 110_000, length: 144_000, gain: Gain(dB: 4)!))
        #expect(studio.session.clip("P")?.clip == before.clip("P")?.clip)
        #expect(studio.session.files["f NR"] == before.files["f NR"], "the rendered file stays in the pool")
        let after = studio.session
        try studio.undo()
        #expect(studio.session == before, "Undo puts back the rendered file")
        #expect(!studio.canUndo, "one undo entry")
        try studio.redo()
        #expect(studio.session == after, "redo")
        await model.close()
    }
}
