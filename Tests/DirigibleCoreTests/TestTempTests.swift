import Foundation
import Testing

/// Test processes run at the same time, and each one makes a root in the same temporary folder.
struct TestTempTests {
    /// A second root keeps the fixtures under the first.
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
