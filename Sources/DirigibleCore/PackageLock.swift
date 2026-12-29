import Foundation

/// An exclusive `flock` on `<package>/.lock`, held for the life of the value (decision 0012).
/// The kernel releases it when the process dies, so a crash leaves no stale lock. The lock file
/// is never deleted.
public final class PackageLock: Sendable {
    /// -1 when the value is unlocked: a volume without flock (ENOTSUP), or a package that no
    /// process of the user can write and that has no lock file (EROFS, EACCES, EPERM).
    private let descriptor: Int32
    /// The package path of the open.
    private let url: URL
    /// The identity of the package, read once at the open (decision 0042): `fstat` of the lock
    /// descriptor, else `stat` of the `.lock` path, else nil (a package with no lock file, which no
    /// process of the user can write).
    public let identity: PackageID?

    /// Throws `.locked` when another holder has the lock, `.readFailed(ENOENT)` when the package
    /// does not exist, and `.unsafeItem(".lock")` when `.lock` is a link, is not a regular file, or
    /// has more than 1 link: a link or a hard link can name the lock of another package, and `flock`
    /// of a FIFO gives ENOTSUP. A volume without flock (ENOTSUP) gives an unlocked value
    /// (ponytail: SMB packages keep the 0011 race; fix it when a user needs it). So does a
    /// package without a lock file on a read-only volume (EROFS) or in a folder without write
    /// access (EACCES, EPERM): no process of the user can write the package. With a lock file,
    /// flock works there. The initializer is not public: Swift can release a local value after
    /// its last use, before the save. A scoped caller uses `withLock`; a long holder keeps the
    /// value in a stored property.
    package init(_ package: URL) throws(SessionFileError) {
        url = package
        // Read-only, so an existing lock file opens in a package folder without write access.
        let descriptor = open(
            package.appending(path: ".lock").path, O_RDONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            let code = errno
            if code == ELOOP { throw .unsafeItem(".lock") }
            // A lock file without read access in a folder with write access still throws.
            let noWriteAccess = (code == EACCES || code == EPERM) && access(package.path, W_OK) != 0
            if code == EROFS || noWriteAccess {
                self.descriptor = -1
                identity = PackageID(lockFileOf: package)
                return
            }
            throw code == ENOENT ? .readFailed(errno: ENOENT) : .writeFailed(step: "lock", errno: code)
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            let code = errno
            close(descriptor)
            throw .readFailed(errno: code)
        }
        // A volume that reports 0 links still opens.
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink <= 1 else {
            close(descriptor)
            throw .unsafeItem(".lock")
        }
        identity = PackageID(info)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            if code == ENOTSUP {
                self.descriptor = -1
                return
            }
            throw code == EWOULDBLOCK ? .locked : .writeFailed(step: "flock", errno: code)
        }
        self.descriptor = descriptor
    }

    /// Unlocks before the close. flock belongs to the open file, and a child process between
    /// posix_spawn and exec holds a copy of it, so a close alone can leave the lock held.
    deinit {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }

    /// False for an unlocked value (see `descriptor`): then another process can write the package.
    public var isHeld: Bool { descriptor >= 0 }

    /// The current path of the package that the lock holds (decision 0014, probe P11). A rename or
    /// a move on the same volume moves the lock file with the package, and `F_GETPATH` gives the
    /// new path. After a move to another volume or a delete, `F_GETPATH` gives the old path with
    /// no error, so the path must still hold the locked file: the same device and inode
    /// (`descriptorPath`). Else it throws `.packageMoved`. An unlocked value gives the path of the
    /// open.
    public func package() throws(SessionFileError) -> URL { try package(afterRead: {}) }

    /// `package()` with the test seam of `descriptorPath`.
    package func package(afterRead: () -> Void) throws(SessionFileError) -> URL {
        guard descriptor >= 0 else { return url }
        guard case .at(let path) = descriptorPath(descriptor, sameFile: true, afterRead: afterRead) else {
            throw .packageMoved
        }
        return URL(filePath: path).deletingLastPathComponent()
    }

    /// The flush check of a take (decision 0014): it throws `.packageMoved` only when two reads
    /// agree that the package is gone (`descriptorPath`). A read that fails is no fault, so a
    /// transient error cuts no segment; a segment open still refuses it through `package()`. An
    /// unlocked value has no check.
    package func checkPackage(afterRead: () -> Void = {}) throws(SessionFileError) {
        guard descriptor >= 0 else { return }
        switch descriptorPath(descriptor, sameFile: true, afterRead: afterRead) {
        case .gone: throw .packageMoved
        case .at, .unknown: return
        }
    }

    /// The free bytes of the volume of the package for a normal process: `fstatfs` on the lock
    /// descriptor, which follows a rename (probe P14). An unlocked value runs `statfs` on the path
    /// of the open. `volumeAvailableCapacityForImportantUsage` also counts purgeable space, which a
    /// write cannot use now. The value saturates at `Int64.max` (some network volumes report more),
    /// so a caller never adds to it or multiplies it. An errno gives 0.
    public func freeBytes() -> Int64 { freeBytesIfKnown() ?? 0 }

    /// `freeBytes()` with nil for an errno: a disk that is away gives no answer, and that is no full
    /// disk.
    package func freeBytesIfKnown() -> Int64? { volumeFreeBytes(descriptor: descriptor, path: url.path) }

    /// Takes the lock, runs `body`, and releases the lock after `body` returns or throws. A lock
    /// error goes through `locked`, and then `body` does not run.
    public static func withLock<Result, Failure: Error>(
        _ package: URL, locked: (SessionFileError) -> Failure, _ body: (PackageLock) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        let lock: PackageLock
        do {
            lock = try PackageLock(package)
        } catch {
            throw locked(error)
        }
        return try withExtendedLifetime(lock) { () throws(Failure) -> Result in try body(lock) }
    }
}

/// The path of an open file: where it is now, gone from its path, or not known.
package enum DescriptorPath: Equatable, Sendable {
    case at(String)
    case gone
    case unknown
}

/// The path of an open file (decision 0014, probe P11). After a delete or a move to another volume,
/// `F_GETPATH` gives the old path with no error, so `stat` of that path must find the file; with
/// `sameFile`, also the device and the inode of `descriptor`. `.gone` needs two reads that agree:
/// a rename between the `F_GETPATH` and its `stat` gives a new path at the second read. A failed
/// `F_GETPATH`, `fstat`, or a `stat` error other than ENOENT and ENOTDIR gives `.unknown`.
/// `afterRead` runs after the first `F_GETPATH` (tests only).
package func descriptorPath(_ descriptor: Int32, sameFile: Bool, afterRead: () -> Void = {}) -> DescriptorPath {
    var held = stat()
    guard !sameFile || fstat(descriptor, &held) == 0 else { return .unknown }
    /// True when `path` holds the file, false when the file is not there, nil for another error.
    func holds(_ path: String) -> Bool? {
        var there = stat()
        guard stat(path, &there) == 0 else { return errno == ENOENT || errno == ENOTDIR ? false : nil }
        return !sameFile || (there.st_dev == held.st_dev && there.st_ino == held.st_ino)
    }
    func read() -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
        return String(cString: &buffer)
    }
    guard let first = read() else { return .unknown }
    afterRead()
    switch holds(first) {
    case true?: return .at(first)
    case nil: return .unknown
    case false?: break
    }
    guard let second = read() else { return .unknown }
    switch holds(second) {
    case true?: return .at(second)
    case false? where second == first: return .gone
    default: return .unknown
    }
}

/// The identity of a package: the device and the inode of its `.lock` file (decision 0042). A move
/// or a rename on its volume keeps it; a copy of the package gets another one.
public struct PackageID: Hashable, Sendable {
    private let device: dev_t
    private let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    /// The identity of the `.lock` file of `package`, or nil when `stat` finds none.
    public init?(lockFileOf package: URL) {
        var info = stat()
        guard stat(package.appending(path: ".lock").path, &info) == 0 else { return nil }
        self.init(info)
    }

    /// The one compare of two identities: true only for two equal values. A nil never matches, so a
    /// package with no identity counts as another package, and a paste copies its files.
    public static func same(_ a: PackageID?, _ b: PackageID?) -> Bool {
        guard let a, let b else { return false }
        return a == b
    }
}

/// The free bytes of a volume for a normal process: `fstatfs` on `descriptor` when it is 0 or
/// more, else `statfs` on `path`, saturated at `Int64.max`. Nil for an errno, so each caller
/// names its own error value.
package func volumeFreeBytes(descriptor: Int32, path: String) -> Int64? {
    var info = statfs()
    let status = descriptor >= 0 ? fstatfs(descriptor, &info) : statfs(path, &info)
    guard status == 0 else { return nil }
    return saturatedFreeBytes(available: info.f_bavail, blockSize: info.f_bsize)
}

/// The free bytes of `available` blocks of `blockSize` bytes, saturated at `Int64.max`. Some
/// SMB, FUSE, and network volumes report an `f_bavail` over `Int64.max`; a trap there would
/// crash a take or a save.
func saturatedFreeBytes(available: UInt64, blockSize: UInt32) -> Int64 {
    let (product, overflow) = Int64(clamping: available).multipliedReportingOverflow(by: Int64(blockSize))
    return overflow ? .max : product
}
