import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The `clip_repair` tool of `dirigible mcp` on the files (decision 0064, criterion C12).
/// The packages of `DenoiseCommandTests`; the tool and the command each get their own copy.
struct MCPRepairTests {
    /// C12: the tool gives the lines and the session of `clip repair`.
    @Test func toolMatchesCommand() async throws {
        let (cli, tool) = (try DenoiseCommandTests.package(), try DenoiseCommandTests.package())

        let run = try await cli.run("clip", "repair", "PKG", "c1", "c2", "--rumble", "120", "--clipping", "95")
        let arguments: [String: Any] = ["package": tool.path, "clips": ["c1", "c2"], "rumble": 120, "clipping": 95]
        let answers = try await mcp([toolCall(1, "clip_repair", arguments)])

        try #require(run.status == 0, "\(run)")
        #expect(toolResult(answer(answers, id: 1)) == (String(run.stdout.dropLast()), false), "\(answers)")
        #expect(try cli.holdsTheSameSession(as: tool), "the tool and the command differ")
        #expect(DenoiseCommandTests.clips(tool) == DenoiseCommandTests.clips(cli))
        let effects = try RepairCommandTests.effects(of: tool)
        #expect(effects == [.declip(Declip(percent: 95)!), .rumble(Rumble(hertz: 120)!)], "\(effects)")
    }
}
