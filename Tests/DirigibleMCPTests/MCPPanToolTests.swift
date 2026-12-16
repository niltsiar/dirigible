import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_pan` on a package that the app has open (decision 0085 D8, C8): a call is one undo step of
/// the window, a bad value changes nothing, and the call is a step of `batch`. Fixture:
/// `LivePackage` (`t1`, `t2`, each at the center).
@MainActor
struct MCPPanToolTests {
    /// Position -40: one edit, and one undo gives back the center. Position 101 is refused and makes
    /// no edit.
    @Test func aCallIsOneUndoStepOfTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(folder.socket, "track_pan", ["package": package.path, "track": "t1", "position": -40])
        let refused = await send(folder.socket, "track_pan", ["package": package.path, "track": "t2", "position": 101])

        guard case .reply(.result(_, false)) = outcome else {
            Issue.record("C8: position -40 was refused: \(outcome)")
            return
        }
        #expect(studio.session.track("t1")?.pan.position == -40, "C8")
        guard case .reply(.result(_, true)) = refused else {
            Issue.record("C8: position 101 was not refused: \(refused)")
            return
        }
        #expect(studio.sessionRevision == revision + 1, "C8: one call is one edit, and the refusal makes none")
        try studio.undo()
        #expect(studio.session == before, "C8: one undo gives back the center")
    }

    /// A batch of `track_pan` and `track_gain` is one edit, and one undo gives back both.
    @Test func aPanCallIsAStepOfABatch() async throws {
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
                    LiveBatchTests.call("track_pan", ["track": "t2", "position": 100]),
                    LiveBatchTests.call("track_gain", ["track": "t1", "db": -3]),
                ],
            ])

        guard case .reply(.result(_, false)) = outcome else {
            Issue.record("C8: the batch was refused: \(outcome)")
            return
        }
        #expect(studio.session.track("t2")?.pan.position == 100, "C8: the pan step")
        #expect(studio.session.track("t1")?.gain == Gain(dB: -3), "the gain step runs after the pan step")
        #expect(studio.sessionRevision == revision + 1, "C8: the batch is one edit")
        try studio.undo()
        #expect(studio.session == before, "C8: one undo gives back the pan and the gain")
    }
}
