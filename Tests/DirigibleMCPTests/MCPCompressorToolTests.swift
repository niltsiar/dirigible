import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `track_compressor` on a package that the app has open (decision 0084 D7, C10): a call is one undo
/// step of the window, and a bad value changes nothing. Fixture:
/// `LivePackage` (`t1`, `t2`, each with the compressor off).
@MainActor
struct MCPCompressorToolTests {
    /// Amount 40: one edit, one line, and one undo gives back the compressor off. Amount 0 gives the
    /// amount rule and makes no edit.
    @Test func aCallIsOneUndoStepOfTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)

        let outcome = await send(
            folder.socket, "track_compressor", ["package": package.path, "tracks": ["t1"], "amount": "40"])
        let refused = await send(
            folder.socket, "track_compressor", ["package": package.path, "tracks": ["t2"], "amount": "0"])

        #expect(outcome == .reply(.result(text: "t1: compressor 40", isError: false)), "C10: \(outcome)")
        #expect(studio.session.track("t1")?.compressor.amount?.value == 40)
        guard case .reply(.result(let text, true)) = refused else {
            Issue.record("C10: amount 0 was not refused: \(refused)")
            return
        }
        #expect(text.hasPrefix("An amount is"), "\(text)")
        #expect(studio.sessionRevision == revision + 1, "C10: one call is one edit, and the refusal makes none")
        try studio.undo()
        #expect(studio.session == before, "C10: one undo gives back the compressor off")
    }
}
