import Foundation

/// A new folder `/tmp/dmcp-<pid>-XXXXXX`, short enough for a socket path (`sun_path` holds 104 bytes, and the
/// temporary folder of the account is longer), removed at deinit off the calling thread.
/// `scripts/sweep-test-temp.sh` removes it after a kill. `atexit` runs handlers in reverse order, so `init`
/// reads `TestTemp.root` first: the removal of the root then runs after the wait for `FolderRemovals`.
public final class SocketFolder {
    public let url: URL
    public var socket: URL { url.appending(path: "mcp.sock") }

    public init() throws {
        _ = TestTemp.root
        var template = Array("/tmp/dmcp-\(getpid())-XXXXXX".utf8CString)
        // `mkdtemp` returns a pointer into `template`, which is valid only in this closure.
        url = try template.withUnsafeMutableBufferPointer {
            guard let made = mkdtemp($0.baseAddress!) else { throw POSIXError(.EIO) }
            return URL(filePath: String(cString: made))
        }
    }

    deinit { FolderRemovals.remove(url) }
}
