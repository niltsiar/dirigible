import DirigibleCore
import Foundation
import Testing

/// `clip duplicate` and `clip duplicate-clips` (decision 0053, C14, C15). The package of
/// `PasteFromCommandTests.package`: track t1 with clips A (0..<24 000) and C (24 000..<48 000) of
/// file take1-mic.
struct DuplicateCommandTests {
    let package: TemporaryPackage

    init() throws {
        package = try PasteFromCommandTests.package(tone: true, track: "t1", rate: 48_000)
    }

    /// C15: a duplicate of 0..<24 000 prints the pasted ID and saves. The copy lies at 24 000, over C.
    @Test func duplicatesAndPrints() async throws {
        let result = try await package.run("clip", "duplicate", "PKG", "--track", "t1", "--from", "0", "--to", "24000")

        #expect(result == CLIResult(status: 0, stdout: "A@24000\n", stderr: ""))
        let clips = try package.read().track("t1")?.clips
        #expect(clips?.map(\.id) == ["A", "A@24000"])
        #expect(clips?.map(\.start) == [0, 24_000])
    }
}
