import Foundation

/// The folder of this test process for its fixtures: `DirigibleTestRun-<pid>` in the user temp
/// folder. The process removes it at exit. `scripts/sweep-test-temp.sh` removes the folder of a
/// process that a signal ended.
enum TestTemp {
    static let root: URL = {
        let files = FileManager.default
        let name = "DirigibleTestRun-\(getpid())"
        var url = files.temporaryDirectory.appending(path: name)
        if files.fileExists(atPath: url.path), (try? files.removeItem(at: url)) == nil {
            url = files.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)")
        }
        try? files.createDirectory(at: url, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: TestTemp.root) }
        return url
    }()
}
