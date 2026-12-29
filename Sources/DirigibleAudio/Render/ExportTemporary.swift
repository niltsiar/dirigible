import DirigibleCore
import Foundation

/// Makes and opens the temporary file of an export at `path`. The flock tells the sweep of another
/// export to this target that the file is live. It holds on APFS, exFAT, and FAT (probe g1-flock). A
/// volume with no locks gets the file with no lock. A `descriptor` below 0 has its `errno`.
func openExportTemporary(_ path: String) -> (descriptor: Int32, errno: Int32) {
    var held = open(path, O_RDWR | O_CREAT | O_EXCL | O_EXLOCK | O_CLOEXEC, 0o644)
    if held < 0, lacksFlock(errno) {
        held = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    }
    return (held, held < 0 ? errno : 0)
}

/// Removes the temporary files of the exports to `url` that died (a kill, a crash). First it
/// removes each `.<name>.<UUID>.tmp` in the folder of `url` that no export holds an flock on. A
/// live export holds one, so its file stays. Then it removes each `.<name>.<UUID>.tag.tmp` with no
/// `.tmp` file of the same UUID: a live export makes its `.tag.tmp` file after its `.tmp` file
/// and removes it first. A name with no UUID stays: the export did not make it.
func removeExportLeftovers(of url: URL) {
    let folder = url.deletingLastPathComponent()
    let prefix = leftoverPrefix(url)
    func names(_ suffix: String) -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return all.filter {
            $0.hasPrefix(prefix) && $0.hasSuffix(suffix)
                && UUID(uuidString: String($0.dropFirst(prefix.count).dropLast(suffix.count))) != nil
        }
    }
    for name in names(".tmp") {
        let path = folder.appending(path: name).path
        let dead = open(path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        guard dead >= 0 else { continue }
        unlink(path)
        close(dead)
    }
    for name in names(tagSuffix)
    where !FileManager.default.fileExists(
        atPath: folder.appending(path: "\(name.dropLast(tagSuffix.count)).tmp").path)
    {
        unlink(folder.appending(path: name).path)
    }
}

/// The start of the name of each temporary file of an export to `url`; a UUID follows it.
func leftoverPrefix(_ url: URL) -> String { ".\(url.lastPathComponent)." }

/// The suffix of the tagged copy of an M4A export.
let tagSuffix = ".tag.tmp"

/// The longest target name in UTF-8 bytes whose `.<name>.<UUID>.tag.tmp` name fits the 255 bytes
/// of a file name on APFS: 209.
let exportNameLimit =
    255 - (leftoverPrefix(URL(filePath: "/x")).utf8.count - 1) - UUID().uuidString.utf8.count - tagSuffix.utf8.count
