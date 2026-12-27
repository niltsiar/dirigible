import Foundation
import Testing

/// The refusals of `dirigible export`, `dirigible render`, and `dirigible chapters export`. The
/// MCP tools give the same texts (decision 0041), so these tests pin each text byte for byte.
extension ExportCommandTests {
    /// C19: an output file inside the session package is refused before any write, also with
    /// `--replace`, so no export, render, or chapters file can replace a take.
    @Test(arguments: [
        ["export", "PKG", "--out", "Clips/f1.wav", "--replace"],
        ["export", "PKG", "--preset", "master", "--out", "Clips/f1", "--replace"],
        ["render", "PKG", "--out", "Clips/new.caf"],
        ["chapters", "export", "PKG", "--out", "Clips/f1.json", "--replace"],
    ])
    func anOutInsideThePackageIsRefused(arguments: [String]) async throws {
        let clips = package.url.appending(path: "Clips")
        let take = try Data(contentsOf: clips.appending(path: "f1.wav"))

        let result = try await package.run(
            arguments.map { $0.hasPrefix("Clips/") ? package.url.appending(path: $0).path : $0 })

        #expect(result.status == 64, "the exit of \(arguments[0])")
        #expect(
            result.stderr.hasPrefix("Error: The output file must be outside the session package.\n"),
            "the package refusal: \(result.stderr)")
        #expect(try Data(contentsOf: clips.appending(path: "f1.wav")) == take, "the take")
        #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path) == ["f1.wav"], "the Clips folder")
    }
}
