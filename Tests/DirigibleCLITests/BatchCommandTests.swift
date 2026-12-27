import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible batch <package> <file|->` (decision 0063): the calls of the tool `batch` as one
/// read-edit-save. Exit 0, 1, 2, 3, and 64 (decision 0011).
struct BatchCommandTests {
    let package: TemporaryPackage

    init() throws { package = try MCPBatchToolTests.fixture() }

    /// Writes `text` next to the package and returns its path.
    func file(_ text: String, in package: TemporaryPackage) throws -> String {
        let url = package.folder.appending(path: "calls.json")
        try Data(text.utf8).write(to: url)
        return url.path
    }

    func json(_ calls: [[String: Any]]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: calls), as: UTF8.self)
    }

    func run(_ calls: [[String: Any]], on package: TemporaryPackage? = nil) async throws -> CLIResult {
        let package = package ?? self.package
        return try await package.run("batch", "PKG", try file(try json(calls), in: package))
    }

    @Test func exit3RefusesARippleOnASplitTake() async throws {
        let take = try await MCPBatchToolTests.takePackage()
        let before = try take.xml()

        let result = try await run(MCPBatchToolTests.splitThenRipple, on: take)

        let text = "calls[1] clip_ripple_delete failed, so the batch changed nothing: "
        #expect(result.status == 3 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr == "Error: \(text)\(splitTakeMessage(take.path))\n", "\(result.stderr)")
        #expect(try take.xml() == before)
    }
}
