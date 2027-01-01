import ArgumentParser
import Foundation
import Testing

@testable import DirigibleCLI
@testable import DirigibleMCP

/// `dirigible --instructions`, `dirigible skill show`, and `dirigible skill path` (decision 0051).
struct AgentManualCommandTests {
    @Test func theFlagPrintsTheInstructionsOfBothEras() async throws {
        let printed = try await dirigible("--instructions")
        #expect(printed.status == 0 && printed.stderr.isEmpty, "\(printed)")
        #expect(printed.stdout.hasSuffix("\n") && printed.stdout.contains("Recipes (also MCP prompts):"))
        let legacy = try await mcp([MCPProtocolTests.initializeLine])
        let modern = try await mcp([MCPProtocolTests.discoverLine])
        let served = [
            result(answer(legacy, id: 1))["instructions"] as? String,
            result(answer(modern, id: "server-discover-probe-1"))["instructions"] as? String,
        ]
        let text = String(printed.stdout.dropLast())
        #expect(served.allSatisfy { $0 == text }, "the instructions of the server differ from --instructions")
    }

    /// C5: each `dirigible ...` span of the manual, the skill, and the recipes parses.
    @Test(.tags(.goodTest)) func eachCommandExampleParses() {
        let texts = [AgentManual.instructions, AgentManual.skill] + AgentManual.recipes.map(\.steps)
        let lines = texts.flatMap(ManualScan.commandLines)
        #expect(lines.count >= 6, "the scan found \(lines)")
        for line in lines { #expect(Self.parses(line), "\(line) does not parse") }
    }

    /// The span with each `<hole>` filled parses with the root parser.
    static func parses(_ line: String) -> Bool {
        let filled = line.replacing(/<([^>]+)>/) { hole in
            switch hole.1 {
            case "package", "p": "/tmp/Show.dirigible"
            case let name where name.hasSuffix(".mp3"): "/tmp/out.mp3"
            case "seconds", "frame", "number": "10"
            default: "x"
            }
        }
        let words = filled.split(separator: " ").map(String.init)
        guard words.first == "dirigible" else { return false }
        return (try? Dirigible.parseAsRoot(Array(words.dropFirst()))) != nil
    }
}
