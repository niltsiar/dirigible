import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_gate` on a package that the app has open (decision 0088 D9, C10): a call is one undo
/// step of the window, a bad value changes nothing, and the call is a step of `batch`. Fixture:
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

    /// A batch of `track_gate` on two tracks and `track_gain` is one edit, and one undo gives back
    /// both.
    @Test func aNoiseGateCallIsAStepOfABatch() async throws {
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
                    LiveBatchTests.call("track_gate", ["tracks": ["t1", "t2"], "range": 8, "bypass": true]),
                    LiveBatchTests.call("track_gain", ["track": "t1", "db": -3]),
                ],
            ])

        guard case .reply(.result(_, false)) = outcome else {
            Issue.record("C10: the batch was refused: \(outcome)")
            return
        }
        let expected = TrackNoiseGate(NoiseGate(threshold: -55, range: 8), isBypassed: true)
        for id: TrackID in ["t1", "t2"] {
            #expect(studio.session.track(id)?.noiseGate == expected, "C10: \(id)")
        }
        #expect(studio.session.track("t1")?.gain == Gain(dB: -3), "the gain step runs after the noise gate step")
        #expect(studio.sessionRevision == revision + 1, "C10: the batch is one edit")
        try studio.undo()
        #expect(studio.session == before, "C10: one undo gives back the noise gate and the gain")
    }
}
