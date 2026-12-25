import DirigibleCore
import Foundation
import Testing

/// C46: `dirigible record` writes a `-cli-` journal that ends with `app quit` (decision 0059).
struct RecordJournalTests {
    /// The take does not start: the armed track is not in the session.
    @Test func aFailedRecordEndsItsJournalWithQuit() async throws {
        let package = try TemporaryPackage(Session(sampleRate: 48_000))
        let logs = package.folder.appending(path: "logs")

        let result = try await dirigible(["record", package.path, "--seconds", "1", "--arm", "t9"], logs: logs)

        #expect(result.status == 1)
        #expect(result.stderr.contains("no track \"t9\""), "stderr: \(result.stderr)")
        let journals = try TakeCommandTests.journals(in: logs)
        let (name, lines) = try #require(journals.first, "no journal file")
        try #require(journals.count == 1 && name.contains("-cli-"), "files: \(journals.keys)")
        #expect(lines.contains { $0.contains("\ttake\tstart-request\t") }, "lines: \(lines)")
        #expect(lines.last?.split(separator: "\t").dropFirst(4).prefix(2) == ["app", "quit"], "lines: \(lines)")
    }
}
