import Foundation

/// The folder of this test target for its fixtures, in the user temp folder. The process removes it
/// at exit. `scripts/sweep-test-temp.sh` removes the folder of a process that a signal ended.
enum TestTemp {
    static let root: URL = {
        let url = newRoot()
        atexit { try? FileManager.default.removeItem(at: TestTemp.root) }
        return url
    }()

    /// A new folder `DirigibleTestRun-<pid>-<UUID>`. All test targets run in one process, each with
    /// its own copy of this type, so each copy makes a folder of its own and removes no other.
    static func newRoot() -> URL {
        let name = "DirigibleTestRun-\(getpid())-\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
