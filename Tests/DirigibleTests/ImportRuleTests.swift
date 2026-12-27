import Foundation
import Testing

/// DirigibleCore imports only Foundation (decision 0002), DirigibleTimeline imports only
/// Foundation and DirigibleCore (decision 0020), and DirigibleMCP imports only Foundation,
/// Observation (for the `@Observable` server), os (the logger), DirigibleCore, and DirigibleAudio (decision 0046). SwiftPM cannot stop a target from importing
/// a system framework, so this test reads the sources.
struct ImportRuleTests {
    @Test(.tags(.goodTest)) func mcpImportsOnlyFoundationObservationOsCoreAndAudio() throws {
        try checkImports(
            of: "DirigibleMCP", allowed: ["Foundation", "Observation", "os", "DirigibleCore", "DirigibleAudio"])
    }

    private func checkImports(of target: String, allowed: Set<String>) throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/\(target)").standardized
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty, "No Swift files in \(folder.path)")

        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            for line in lines {
                if let module = importedModule(String(line)), !allowed.contains(module) {
                    Issue.record("\(file.lastPathComponent) imports \(module)")
                }
            }
        }
    }

    private func importedModule(_ line: String) -> String? {
        let pattern =
            /^\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_]\w*)/
        guard let match = try? pattern.firstMatch(in: line) else { return nil }
        return String(match.1)
    }
}
