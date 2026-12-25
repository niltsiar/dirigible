import Foundation

/// A unique temporary folder under `parent`, removed at deinit off the calling thread.
/// The deinit of a folder in a `@MainActor` suite runs on the main thread. A synchronous
/// remove there held the main actor for a third of a full run (process sample, 2026-09-25).
public final class TemporaryFolder {
    public let url: URL

    public init(in parent: URL = TestTemp.root) throws {
        url = parent.appending(path: "TemporaryFolder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { FolderRemovals.remove(url) }
}

/// Removes folders one at a time on a serial utility queue, so parallel deinits do not add
/// threads that compete for the disk. The process waits for the removals at exit, so no folder
/// stays in the temporary directory.
public enum FolderRemovals {
    private static let queue = DispatchQueue(label: "FolderRemovals", qos: .utility)
    private static let group: DispatchGroup = {
        atexit { FolderRemovals.group.wait() }
        return DispatchGroup()
    }()

    public static func remove(_ url: URL) {
        queue.async(group: group) { try? FileManager.default.removeItem(at: url) }
    }
}

/// True when the name of an item in `folder` starts with `prefix`. An export writes each part to a
/// temporary file, so with `Gate.waitOnce(when:)` it holds the chunk loop of one part.
public func hasItem(in folder: URL, prefix: String) -> Bool {
    let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return items.contains { $0.hasPrefix(prefix) }
}

/// The silence and first-record limit of a test writer that no test reaches: one day. A loaded
/// full suite holds a test for more than 60 s, and a watchdog that fires in a test gives a second
/// attach that the test did not ask for. A watchdog test sets its own limit.
public let noWatchdog = Duration.seconds(86_400)
