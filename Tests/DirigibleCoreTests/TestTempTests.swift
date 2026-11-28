import Foundation
import Testing

/// All test targets run in one test process, and each target has its own copy of `TestTemp`.
struct TestTempTests {
    /// The root that a second target makes keeps the fixtures under the root of the first.
    @Test func aSecondRootKeepsTheFixturesOfTheFirst() throws {
        let first = TestTemp.newRoot()
        defer { try? FileManager.default.removeItem(at: first) }
        let fixture = first.appending(path: "fixture")
        try Data("x".utf8).write(to: fixture)

        let second = TestTemp.newRoot()
        defer { try? FileManager.default.removeItem(at: second) }

        #expect(FileManager.default.fileExists(atPath: fixture.path))
        #expect(first != second)
        for root in [first, second] {
            #expect(root.lastPathComponent.hasPrefix("DirigibleTestRun-\(getpid())-"), "\(root.path)")
        }
    }
}
