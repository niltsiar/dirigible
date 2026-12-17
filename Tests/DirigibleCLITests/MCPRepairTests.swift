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

    /// C12: no effect and a value past its end give an argument error with the text of the command,
    /// and change nothing. `clip_repair` has no sibilance argument: the live de-ess of `track_deess`
    /// replaces the de-ess render (decision 0086, C10 b).
    @Test(
        arguments: [
            ([:], "Give at least one repair: rumble or clipping."),
            (["sibilance": 10], "There is no argument \"sibilance\"."),
            (["rumble": 80, "sibilance_hz": 5_000], "There is no argument \"sibilance_hz\"."),
            (["rumble": 301], "The argument \"rumble\" must be an integer from 20 to 300."),
            (["clipping": 89], "The argument \"clipping\" must be an integer from 90 to 100."),
            (["rumble": "80"], "The argument \"rumble\" must be an integer from 20 to 300."),
        ] as [([String: any Sendable], String)])
    func badArgumentRefused(extra: [String: any Sendable], text: String) async throws {
        let package = try DenoiseCommandTests.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))
        let arguments: [String: any Sendable] = ["package": package.path, "clips": ["c1"]]

        let answers = try await mcp([toolCall(1, "clip_repair", arguments.merging(extra) { $1 })])

        #expect(toolResult(answer(answers, id: 1)) == (text, true), "\(extra): \(answers)")
        #expect(try package.xml() == before.0 && DenoiseCommandTests.clips(package) == before.1)
    }

    /// The stop text of a long call names the repair, not the noise reduction, and the noise
    /// reduction keeps its name.
    @Test func serverStopNamesTheRender() {
        let repair = ClipRenderWork(clips: ["c1"], request: ClipRenderRequest(Treatment(.rumble(.standard))))
        let noise = ClipRenderWork(clips: ["c1"], request: ClipRenderRequest(Treatment(.noise(.standard))))
        let humOnly = ClipRenderWork(
            clips: ["c1"], request: ClipRenderRequest(Treatment(.hum(.hz50)), removing: [.noise]))

        #expect(
            serverStopMessage(.clipRender(repair))
                == "Dirigible stopped its agent server, so the repair stopped. No clip changed.")
        #expect(
            serverStopMessage(.clipRender(noise))
                == "Dirigible stopped its agent server, so the noise reduction stopped. No clip changed.")
        #expect(serverStopMessage(.clipRender(humOnly)).contains("the noise reduction stopped"))
    }
}
