import Foundation

/// An exclusive `flock` on `<package>/.lock`, held for the life of the value (decision 0012).
/// The kernel releases it when the process dies, so a crash leaves no stale lock. The lock file
/// is never deleted. When the disk of the package goes away and comes back, the value locks the
/// package again (`renew`, decision 0014).
/// It is `@unchecked Sendable`: `stateLock` guards each access to `state`, and no file call runs
/// under it.
public final class PackageLock: @unchecked Sendable {
    private struct State {
        /// -1 when the value is unlocked: a volume without flock (ENOTSUP), or a package that no
        /// process of the user can write and that has no lock file (EROFS, EACCES, EPERM).
        var descriptor: Int32
        /// The last known package path.
        var url: URL
        var identity: PackageID?
        /// The identities on the earlier mounts: a copy from before a renewal has one of them.
        var earlier: [PackageID] = []
        /// The bytes of `session.xml` at the open or the last save. Nil: no renewal.
        var saved: Data?
        /// The bytes of a save whose replace did not end with success: the file can hold them.
        var next: Data?
        /// The descriptors of earlier mounts. They stay open until `deinit`, so no other file gets
        /// the number while a call uses it.
        var dead: [Int32] = []
    }

    private var state: State
    private let stateLock = NSLock()
    /// Held for a whole renewal, so two threads never renew at the same time.
    private let renewal = NSLock()

    private var descriptor: Int32 { stateLock.withLock { state.descriptor } }

    /// The identity of the package at the open (decision 0042): `fstat` of the lock descriptor, else
    /// `stat` of the `.lock` path, else nil (a package with no lock file, which no process of the
    /// user can write). A renewal gives the identity on the new mount.
    public var identity: PackageID? { stateLock.withLock { state.identity } }

    /// True when `origin` is the identity of this package now or on an earlier mount.
    public func isOrigin(_ origin: PackageID?) -> Bool {
        let (identity, earlier) = stateLock.withLock { (state.identity, state.earlier) }
        return PackageID.same(origin, identity) || earlier.contains { PackageID.same(origin, $0) }
    }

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
        // Read-only, so an existing lock file opens in a package folder without write access.
        let descriptor = open(
            package.appending(path: ".lock").path, O_RDONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            let code = errno
            if code == ELOOP { throw .unsafeItem(".lock") }
            // A lock file without read access in a folder with write access still throws.
            let noWriteAccess = (code == EACCES || code == EPERM) && access(package.path, W_OK) != 0
            if code == EROFS || noWriteAccess {
                state = State(descriptor: -1, url: package, identity: PackageID(lockFileOf: package))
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
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            if code == ENOTSUP {
                state = State(descriptor: -1, url: package, identity: PackageID(info))
                return
            }
            throw code == EWOULDBLOCK ? .locked : .writeFailed(step: "flock", errno: code)
        }
        state = State(descriptor: descriptor, url: package, identity: PackageID(info))
    }

    /// Unlocks before the close. flock belongs to the open file, and a child process between
    /// posix_spawn and exec holds a copy of it, so a close alone can leave the lock held.
    deinit {
        for descriptor in state.dead { close(descriptor) }
        guard state.descriptor >= 0 else { return }
        flock(state.descriptor, LOCK_UN)
        close(state.descriptor)
    }

    /// The bytes that a save writes to `session.xml` next. A pull of the disk can cut the save after
    /// its rename, so a renewal accepts them too.
    package func noteSaving(_ data: Data) { stateLock.withLock { state.next = data } }

    /// The bytes that `session.xml` has after an open or a save.
    package func noteSaved(_ data: Data) { stateLock.withLock { (state.saved, state.next) = (data, nil) } }

    /// Locks the package again when its disk went away (`fstat` of `dead` gives EBADF) and is back. It
    /// makes no file. It refuses a package that another holder locks, or whose `session.xml` has other
    /// bytes than the last save or the save that the pull cut. True when the value has another
    /// descriptor than `dead`, also from another thread.
    private func renew(_ dead: Int32) -> Bool {
        renewal.withLock {
            let held = stateLock.withLock { state }
            guard held.descriptor == dead else { return true }
            var info = stat()
            guard let saved = held.saved, fstat(dead, &info) != 0, errno == EBADF else { return false }
            let found = open(
                held.url.appending(path: ".lock").path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard found >= 0 else { return false }
            guard fstat(found, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink <= 1,
                flock(found, LOCK_EX | LOCK_NB) == 0,
                let bytes = try? Data(contentsOf: held.url.appending(path: "session.xml")),
                bytes == saved || bytes == held.next
            else {
                flock(found, LOCK_UN)
                close(found)
                return false
            }
            stateLock.withLock {
                state.dead.append(dead)
                if let identity = state.identity { state.earlier.append(identity) }
                (state.descriptor, state.identity) = (found, PackageID(info))
                (state.saved, state.next) = (bytes, nil)
            }
            return true
        }
    }

    /// False for an unlocked value (see `descriptor`): then another process can write the package.
    public var isHeld: Bool { descriptor >= 0 }

    /// The current path of the package that the lock holds (decision 0014, probe P11). A rename or
    /// a move on the same volume moves the lock file with the package, and `F_GETPATH` gives the
    /// new path. After a move to another volume or a delete, `F_GETPATH` gives the old path with
    /// no error, so the path must still hold the locked file: the same device and inode
    /// (`descriptorPath`). Else it throws `.packageMoved`; an unknown path first gets one `renew`. An
    /// unlocked value gives the path of the open.
    public func package() throws(SessionFileError) -> URL { try package(afterRead: {}) }

    /// `package()` with the test seam of `descriptorPath`.
    package func package(afterRead: () -> Void) throws(SessionFileError) -> URL {
        let (descriptor, url) = stateLock.withLock { (state.descriptor, state.url) }
        guard descriptor >= 0 else { return url }
        var path = descriptorPath(descriptor, sameFile: true, afterRead: afterRead)
        if path == .unknown, renew(descriptor) { path = descriptorPath(self.descriptor, sameFile: true) }
        guard case .at(let found) = path else { throw .packageMoved }
        let package = URL(filePath: found).deletingLastPathComponent()
        stateLock.withLock { state.url = package }
        return package
    }

    /// The flush check of a take (decision 0014): it throws `.packageMoved` only when two reads
    /// agree that the package is gone (`descriptorPath`). A read that fails is no fault, so a
    /// transient error cuts no segment; a segment open still refuses it through `package()`. An
    /// unlocked value has no check.
    package func checkPackage(afterRead: () -> Void = {}) throws(SessionFileError) {
        let descriptor = descriptor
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
    /// disk. An errno tries `renew` once.
    package func freeBytesIfKnown() -> Int64? {
        let (descriptor, url) = stateLock.withLock { (state.descriptor, state.url) }
        if let free = volumeFreeBytes(descriptor: descriptor, path: url.path) { return free }
        guard descriptor >= 0, renew(descriptor) else { return nil }
        return volumeFreeBytes(descriptor: self.descriptor, path: url.path)
    }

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
