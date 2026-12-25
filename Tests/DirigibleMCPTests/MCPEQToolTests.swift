import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_eq` on a package that the app has open (decision 0083 D7, C12): a call is one undo step of
/// the window, and a bad value changes nothing. Fixture:
/// `LivePackage` (`t1`, `t2`, each with the flat EQ).
@MainActor
struct MCPEQToolTests {
    /// Phone with the high-pass off: one edit, one line, and one undo gives back the flat EQ. A mid
    /// gain of 12.5 dB gives the rule of the mid band and makes no edit.
    @Test func aCallIsOneUndoStepOfTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(
            folder.socket, "track_eq",
            ["package": package.path, "tracks": ["t1"], "preset": "phone", "high_pass": "off"])
        let refused = await send(
            folder.socket, "track_eq", ["package": package.path, "tracks": ["t2"], "mid": "3000:12.5:1"])

        let line =
            "t1: eq high-pass off, low shelf 100 Hz 0.0 dB, mid 1500 Hz +4.0 dB Q 0.70, high shelf 3400 Hz -12.0 dB"
        #expect(outcome == .reply(.result(text: line, isError: false)), "\(outcome)")
        let eq = try #require(studio.session.track("t1")?.eq)
        #expect(eq.highPass == nil && eq.mid.hertz == 1_500 && eq.high.gain.tenths == -120, "\(eq)")
        guard case .reply(.result(let text, true)) = refused else {
            Issue.record("a mid gain of 12.5 dB was not refused: \(refused)")
            return
        }
        #expect(text.hasPrefix("A mid band is"), "\(text)")
        #expect(studio.sessionRevision == revision + 1, "one call is one edit, and the refusal makes none")
        try studio.undo()
        #expect(studio.session == before, "one undo gives back the flat EQ")
    }
}
