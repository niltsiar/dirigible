import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The `track_match_voice` tool of `dirigible mcp` on the files (decisions 0049 and 0074). The
/// packages of `MatchVoiceCommandTests`; the tool and the command each get their own copy.
struct MCPMatchVoiceTests {
    static let percent = "amount is a whole percent from 1 to 100."

    /// A batch holds the amount, the bypass, and the remove as steps in one edit, and refuses a
    /// call with `reference` at its index with no step run.
    @Test func batchHoldsTheEditModes() async throws {
        let package = try MatchVoiceCommandTests.package()
        _ = try await package.run("track", "match-voice", "PKG", "--reference", "R", "t1", "t2")
        let calls: [[String: Any]] = [
            ["tool": "track_match_voice", "arguments": ["amount": 30, "tracks": ["t1"]]],
            ["tool": "track_match_voice", "arguments": ["bypass": true, "tracks": ["t1", "t2"]]],
            ["tool": "track_match_voice", "arguments": ["remove": true, "tracks": ["t2"]]],
        ]

        let answer = try await callTool("batch", ["calls": calls], on: package)

        let session = try package.read()
        #expect(!answer.isError, "\(answer)")
        #expect(answer.text.split(separator: "\n").count == 4, "\(answer.text)")
        #expect(session.track("t1")?.match?.amount.percent == 30 && session.track("t1")?.match?.isBypassed == true)
        #expect(session.track("t2")?.match == nil)

        let withReference: [String: Any] = [
            "tool": "track_match_voice", "arguments": ["reference": "R", "tracks": ["t1"]],
        ]
        let refused = try await callTool("batch", ["calls": calls + [withReference]], on: package)
        let reason = "track_match_voice cannot run in a batch: a step is an edit of session.xml only."
        #expect(
            refused == ("calls[3] track_match_voice failed, so the batch changed nothing: \(reason)", true),
            "\(refused)")
        #expect(try package.read() == session)
    }

    /// A cancel before the read, in the middle of it, and at the last check leaves the same
    /// `session.xml`: the call gets no answer and no match.
    @Test func cancelChangesNothing() throws {
        let work = MatchWork(
            tracks: ["t1"], mode: .set(.init(reference: "R", range: nil, amount: nil)))

        let fixture = { try MatchVoiceCommandTests.package() }

        try expectCancelAtEachPoll("the voice match was cancelled.", fixture: fixture) { package, control in
            _ = try work.run(package.url, path: package.path, control: control)
        }
    }
}
