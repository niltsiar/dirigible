import DirigibleCore
import Foundation
import Testing

/// The take sync note of an MCP edit on a closed package (decision 0061, C7).
struct MCPTakeSyncNoteTests {
    /// Take 1 on `t1` from 0 to 48 000, in sync at offset 0.
    static func oneTake() throws -> TemporaryPackage {
        try TakeMapCommandTests.takes([(1, takeStart, 0)])
    }

    static func insert(_ id: Int, _ path: String, at: Int, track: [String] = ["t1"]) -> String {
        toolCall(id, "clip_ripple_insert", ["package": path, "at": at, "length": 24_000, "track": track])
    }

    static let broken = "Take sync: take 1 in sync, offset 0.000 s -> broken from 0:00:00.750 (2 shifts)"

    /// A move under 1 ms keeps its sign and its size in frames: a 1-frame nudge, then a -10-frame
    /// nudge of the one take clip.
    @Test func aSubMillisecondNudgeShowsItsSignAndFrames() async throws {
        let package = try TakeMapCommandTests.takes([(1, takeStart, 48_000)])
        let nudge = { (id: Int, by: Int) in
            toolCall(id, "clip_nudge", ["package": package.path, "clips": ["take1-1-1"], "by": by])
        }

        let answers = try await mcp([nudge(1, 1), nudge(2, -10)])

        #expect(
            toolResult(answer(answers, id: 1))
                == ("OK\nTake sync: take 1 offset 1.000 s -> 1.000 s (+0.000 s, +1 frames)", false))
        #expect(
            toolResult(answer(answers, id: 2))
                == ("OK\nTake sync: take 1 offset 1.000 s -> 1.000 s (-0.000 s, -10 frames)", false))
    }

    /// `clip_paste` from the package itself runs the paste work. The paste of take frames 0 to
    /// 12 000 at 6 000 replaces take frames 6 000 to 18 000, so no other clip plays all of its take
    /// frames: it is no copy, and it breaks the take.
    @Test func aPasteOfTakeAudioGivesTheLine() async throws {
        let package = try Self.oneTake()

        let answers = try await mcp([
            toolCall(
                1, "clip_paste",
                [
                    "package": package.path, "from": 0, "to": 12_000, "track": ["t1"], "at": 6_000,
                    "source": package.path,
                ])
        ])

        let result = toolResult(answer(answers, id: 1))
        #expect(!result.isError, "\(result.text)")
        #expect(
            result.text.split(separator: "\n").last
                == "Take sync: take 1 in sync, offset 0.000 s -> broken from 0:00:00.125 (2 shifts)", "\(result.text)")
    }
}
