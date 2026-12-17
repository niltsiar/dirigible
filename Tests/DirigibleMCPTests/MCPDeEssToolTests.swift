import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_deess` on a package that the app has open (decision 0086, C10 a): a call is one undo
/// step of the window, a bad value changes nothing, and the call is a step of `batch`. Fixture:
/// `LivePackage` (`t1`, `t2`, each with the de-ess off).
@MainActor
struct MCPDeEssToolTests {
    /// A cut of 15 dB: one edit, one line, and one undo gives back the de-ess off. A cut of 0 gives
    /// the cut rule and makes no edit.
    @Test func aCallIsOneUndoStepOfTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(
            folder.socket, "track_deess", ["package": package.path, "tracks": ["t1"], "cut": "15"])
        let refused = await send(folder.socket, "track_deess", ["package": package.path, "tracks": ["t2"], "cut": "0"])

        #expect(outcome == .reply(.result(text: "t1: deess 15 dB at 6000 Hz", isError: false)), "C10: \(outcome)")
        #expect(studio.session.track("t1")?.deess == TrackDeEss(DeEss(hertz: 6_000, decibels: 15)))
        guard case .reply(.result(let text, true)) = refused else {
            Issue.record("C10: cut 0 was not refused: \(refused)")
            return
        }
        #expect(text == "A cut is off or a whole number from 1 to 40.", "\(text)")
        #expect(studio.sessionRevision == revision + 1, "C10: one call is one edit, and the refusal makes none")
        try studio.undo()
        #expect(studio.session == before, "C10: one undo gives back the de-ess off")
    }

    /// A batch of `track_deess` on two tracks and `track_gain` is one edit, and one undo gives back
    /// both.
    @Test func aDeEssCallIsAStepOfABatch() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(
            folder.socket, "batch",
            [
                "package": package.path,
                "calls": [
                    LiveBatchTests.call("track_deess", ["tracks": ["t1", "t2"], "hz": 4_000, "bypass": true]),
                    LiveBatchTests.call("track_gain", ["track": "t1", "db": -3]),
                ],
            ])

        guard case .reply(.result(_, false)) = outcome else {
            Issue.record("C10: the batch was refused: \(outcome)")
            return
        }
        let expected = TrackDeEss(DeEss(hertz: 4_000, decibels: 10), isBypassed: true)
        for id: TrackID in ["t1", "t2"] {
            #expect(studio.session.track(id)?.deess == expected, "C10: \(id)")
        }
        #expect(studio.session.track("t1")?.gain == Gain(dB: -3), "the gain step runs after the de-ess step")
        #expect(studio.sessionRevision == revision + 1, "C10: the batch is one edit")
        try studio.undo()
        #expect(studio.session == before, "C10: one undo gives back the de-ess and the gain")
    }
}
