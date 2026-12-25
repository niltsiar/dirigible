import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

extension LiveToolTests {
    /// C13 of decision 0071 and decision 0046: a live `session_info` has the `rawKept` entries that
    /// the files give. Take 1 on `t1` has a 1.07 ms bow at its middle checkpoint, so the
    /// finalize at the open keeps its CAF for the alignment clause.
    @Test func liveInfoHasTheRawKeptEntries() async throws {
        let package = try LivePackage()
        var session = try Session(contentsOf: package.url)
        try session.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"]))
        try session.write(to: package.url)
        try package.writeSegment(
            latency: 0, firstSampleTime: 0, firstHost: takeStart,
            checkpoints: [(0, 0), (48_000, 1_070_000), (95_999, 0)], frames: 96_000)
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }

        let info = replyText(await send(folder.socket, "session_info", ["package": package.path]))

        let root = try JSONSerialization.jsonObject(with: Data(info.utf8)) as? [String: Any]
        #expect(
            root?["rawKept"] as? [[String: String]] == [["segment": "take1-1-1", "reason": "alignment 1.07 ms"]],
            "session_info: \(info)")
        await studio.settle()
    }
}
