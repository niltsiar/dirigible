import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Apply, the Action pop-up, the texts, and the kept settings of the Silences tab (criteria C29,
/// C33 to C36, and C38).
extension SilencesInspectorTests {
    /// Three silences: A and B of `voice`, and C at 432 000 ..< 504 000 of a 552 000 frame session.
    static let three: [Part] = [.tone(2), .quiet(2.5), .tone(1.5), .quiet(2), .tone(1), .quiet(1.5), .tone(1)]

    /// C29: Apply while stopped edits and the playhead stays stopped; while playing, it edits and the
    /// play goes on. The Marks clear, and the playhead moves by Rule M: a playhead after the cuts
    /// moves left by their length, and a playhead in a cut goes to the cut start. One Undo restores
    /// the session.
    @Test func applyInEachStartState() async throws {
        let (model, studio) = try await open(try await package())
        let before = studio.session
        await model.scanSilences()
        model.timeline.selection = .range(Marks(inPoint: 10_000, outPoint: 20_000, tracks: ["t1"]))
        await studio.perform(.seek(.frame(400_000)))
        model.applySilences()
        #expect(studio.session.end == 312_000, "A and B shortened: \(studio.session.end)")
        #expect(model.timeline.selection == .none, "the Marks stay")
        await model.settleTransport()
        #expect(studio.playhead == 232_000, "a playhead after both cuts: \(studio.playhead)")
        #expect(studio.playback == .stopped, "Apply started a play")
        #expect(model.silences.review == nil && model.silences.note != nil, "the list stays, or no note")
        try studio.undo()
        #expect(studio.session == before && !studio.canUndo, "one Undo does not restore the session")

        await model.scanSilences()
        await studio.perform(.seek(.frame(150_000)))
        model.applySilences()
        await model.settleTransport()
        #expect(studio.playhead == 108_000, "a playhead in the cut A: \(studio.playhead)")
        try studio.undo()

        await model.scanSilences()
        await studio.perform(.seek(.frame(400_000)))
        await studio.perform(.playStop)
        await until("the play runs") { studio.playback != .stopped }
        model.applySilences()
        #expect(studio.session.end == 312_000, "Apply during a play: \(studio.session.end)")
        #expect(studio.playback != .stopped, "the play stopped")
        await model.settleTransport()
        #expect(studio.playhead < 400_000, "the playhead did not follow the cuts: \(studio.playhead)")
        await studio.perform(.pause)
        await model.close()
    }

    /// C33: the Action pop-up sets the action of the selected rows and of no other row, Delete sets
    /// the selected rows to Skip, and the summary counts each action, the time that the cuts remove,
    /// and the new length. A cut removes the silence less its keep, not the whole silence.
    @Test func theActionPopUpSetsOnlyTheSelectedRows() async throws {
        let (model, _) = try await open(try await package(tracks: [Self.three]))
        await model.scanSilences()
        #expect(rows(model).count == 3 && rows(model).allSatisfy { $0.action == .shorten }, "\(rows(model))")
        model.setSilenceAction(.mute, rows: [0, 2])
        #expect(rows(model).map(\.action) == [.mute, .shorten, .mute], "\(rows(model))")
        model.setSilenceAction(.skip, rows: [1])
        #expect(rows(model).map(\.action) == [.mute, .skip, .mute], "Delete: \(rows(model))")
        model.setSilenceAction(.shorten, rows: [0, 1, 2])
        model.setSilenceAction(.mark, rows: [1])
        let summary = try #require(model.silences.review?.summary)
        #expect(summary.counts[.shorten] == 2 && summary.counts[.mark] == 1, "\(summary)")
        #expect(summary.counts[.mute] == 0 && summary.counts[.skip] == 0, "\(summary)")
        #expect(summary.removed == 144_000, "the cuts of A and C: \(summary.removed)")
        #expect(summary.length == 408_000, "552 000 less 144 000: \(summary.length)")
        model.selectSilences([0, 2])
        #expect(model.silences.selectedAction == .shorten && model.silences.selection == [0, 2])
        model.selectSilences([0, 1])
        #expect(model.silences.selectedAction == nil, "two actions are Mixed")
        await model.close()
    }
}
