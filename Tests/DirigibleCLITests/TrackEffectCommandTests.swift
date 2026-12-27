import DirigibleCore
import Foundation
import Testing

/// Each step through `dirigible track <command>` on `cli` and through the `track_<command>` tool on
/// `tool` gives the same lines and the same session.
func expectToolMatchesCommand(
    _ command: String, cli: TemporaryPackage, tool: TemporaryPackage,
    steps: [(command: [String], arguments: [String: Any])], sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for step in steps {
        let run = try await cli.run(["track", command, "PKG"] + step.command)
        let answer = try await callTool("track_\(command)", step.arguments, on: tool)

        try #require(run.status == 0, "\(step.command): \(run)", sourceLocation: sourceLocation)
        #expect(
            answer == (String(run.stdout.dropLast()), false), "\(step.command): \(answer)",
            sourceLocation: sourceLocation)
        #expect(
            try cli.holdsTheSameSession(as: tool), "\(step.command): the tool and the command differ",
            sourceLocation: sourceLocation)
    }
}
