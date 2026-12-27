import DirigibleCore
import Foundation
import Testing

/// The long tools of `dirigible mcp` on the files: progress and cancel (decision 0049). Each stdin
/// is a file, so the whole input is in the buffer of the server when a call starts.
struct MCPLongToolTests {
    let package: TemporaryPackage

    /// Track `t1`: clip `c1` of 1 s (`one.wav`), then clip `c2` of 3 s (`three.wav`), at 48 kHz.
    /// One block of `clipLoudness` is 65,536 frames, so `c1` is one block.
    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "one", path: "one.wav", layout: .stereo, length: 48_000))
        try session.addFile(AudioFile(id: "three", path: "three.wav", layout: .stereo, length: 144_000))
        try session.addTrack("t1", name: "Host", layout: .stereo)
        try session.place(Clip(id: "c1", file: "one", start: 0, offset: 0, length: 48_000), on: "t1")
        try session.place(Clip(id: "c2", file: "three", start: 48_000, offset: 0, length: 144_000), on: "t1")
        package = try TemporaryPackage(session)
        let clips = package.url.appending(path: "Clips")
        try LoudnessCommandTests.writeWAV(clips.appending(path: "one.wav"), seconds: 1)
        try LoudnessCommandTests.writeWAV(clips.appending(path: "three.wav"), seconds: 3)
    }

    private var loudness: [String: Any] { ["package": package.path] }
    private let expected = "c1\t-23.0 LUFS\nc2\t-23.0 LUFS"

    private func has(_ lines: [Answer], id: Int) -> Bool { lines.contains { $0["id"] as? Int == id } }

    /// The `progress` values of the notifications, in order.
    private func progress(_ lines: [Answer]) -> [Double] {
        notifications(lines).compactMap { ($0["params"] as? [String: Any])?["progress"] as? Double }
    }

    /// C20: a call whose cancel is in the buffer before it starts does not run.
    @Test func aCancelledQueuedCallDoesNotRun() async throws {
        let before = try package.xml()
        let lines = try await mcpLines([
            toolCall(2, "loudness", loudness),
            toolCall(3, "clip_gain", ["package": package.path, "clips": ["c1"], "db": 3]),
            cancelLine(3), modernRequest(4, "ping"),
        ])
        #expect(toolResult(answer(lines, id: 2)).text == expected, "the loudness before it runs")
        #expect(has(lines, id: 4), "the ping after the cancel has its answer: \(lines)")
        #expect(!has(lines, id: 3), "the cancelled clip_gain has no answer: \(lines)")
        #expect(try package.xml() == before, "the cancelled clip_gain changed session.xml")
    }

    @Test func aCancelOfAnotherIDChangesNothing() async throws {
        let lines = try await mcpLines([toolCall(2, "loudness", loudness, token: 1), cancelLine(9)])
        #expect(toolResult(answer(lines, id: 2)) == (expected, false), "a cancel of id 9 left the call of id 2")
    }
}
