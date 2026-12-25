import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_pan` on a package that the app has open (decision 0085 D8, C8): a call is one undo step of
/// the window, and a bad value changes nothing. Fixture:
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
}
