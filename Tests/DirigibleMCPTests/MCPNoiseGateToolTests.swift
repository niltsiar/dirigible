import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_gate` on a package that the app has open (decision 0088 D9, C10): a call is one undo
/// step of the window, and a bad value changes nothing. Fixture:
/// `LivePackage` (`t1`, `t2`, each with the noise gate off).
@MainActor
struct MCPNoiseGateToolTests {
    /// Threshold -45: one edit, one line, and one undo gives back the noise gate off. Range 21
    /// gives a refusal and makes no edit.
    @Test func aCallIsOneUndoStepOfTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(
            folder.socket, "track_gate", ["package": package.path, "tracks": ["t1"], "threshold": "-45"])
        let refused = await send(
            folder.socket, "track_gate", ["package": package.path, "tracks": ["t2"], "threshold": "-81"])

        #expect(outcome == .reply(.result(text: "t1: gate -45 dBFS, range 20 dB", isError: false)), "C10: \(outcome)")
        #expect(studio.session.track("t1")?.noiseGate == TrackNoiseGate(NoiseGate(threshold: -45, range: 20)))
        guard case .reply(.result(let text, true)) = refused else {
            Issue.record("C10: threshold -81 was not refused: \(refused)")
            return
        }
        #expect(text.hasPrefix("A threshold is"), "\(text)")
        #expect(studio.session.track("t2")?.noiseGate == .off, "C10: the refusal keeps t2 off")
        #expect(studio.sessionRevision == revision + 1, "C10: one call is one edit, and the refusal makes none")
        try studio.undo()
        #expect(studio.session == before, "C10: one undo gives back the noise gate off")
    }
}
