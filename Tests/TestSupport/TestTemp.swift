import Foundation

/// The folder of the test process for its fixtures, in the folder of `DIRIGIBLE_TEST_TEMP` (the RAM disk of
/// `scripts/ram-temp.sh`), else in the user temp folder. The process removes it
/// at exit. `scripts/sweep-test-temp.sh` removes the folder of a process that a signal ended.
public enum TestTemp {
    public static let root: URL = {
        let url = newRoot()
        atexit { try? FileManager.default.removeItem(at: TestTemp.root) }
        return url
    }()

    /// A new folder `DirigibleTestRun-<pid>-<UUID>`.
    public static func newRoot() -> URL {
        let name = "DirigibleTestRun-\(getpid())-\(UUID().uuidString)"
        let parent = ProcessInfo.processInfo.environment["DIRIGIBLE_TEST_TEMP"].map { URL(filePath: $0) }
        let url = (parent ?? FileManager.default.temporaryDirectory).appending(path: name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
