import DirigibleCore
import Foundation

/// The take of a device writer: its number, and the `Capture/` folder when a segment opens. The
/// package can move during a take (decision 0014), so the folder is a closure.
struct TakeFiles: Sendable {
    let take: Int
    let folder: @Sendable () throws(SessionFileError) -> URL
    /// True when each flush also checks that each segment file is still at its path. A session
    /// package with no lock descriptor (an SMB share) has false: no probe covers that check there.
    var pathCheck = true
    /// The flush check of the package. Nil runs `folder()`, so each throw is a fault: the copy,
    /// with its Trash and rename rules.
    var check: (@Sendable () throws(SessionFileError) -> Void)?
    /// The rate of the WAVs that the finalize writes, for the disk rule. Nil for the second copy,
    /// whose bytes no disk rule reads.
    var sampleRate: Double?

    /// The files of the session take: a segment opens in `Capture/` of the package that `lock`
    /// holds at that time. The flush faults only when two reads agree that the package is gone
    /// (`PackageLock.checkPackage`), and the per-file check needs a lock descriptor. `sampleRate` is
    /// the session rate. `afterRead` is the seam of the flush check (tests only).
    static func session(
        take: Int, lock: PackageLock, sampleRate: Int, afterRead: @escaping @Sendable () -> Void = {}
    ) -> TakeFiles {
        TakeFiles(
            take: take,
            folder: { () throws(SessionFileError) -> URL in try lock.package().appending(path: captureFolderName) },
            pathCheck: lock.isHeld,
            check: { () throws(SessionFileError) in try lock.checkPackage(afterRead: afterRead) },
            sampleRate: Double(sampleRate))
    }

    /// The flush check of the package, with its error as a write error.
    func checkFolder() throws(CaptureError) {
        do throws(SessionFileError) {
            if let check { try check() } else { _ = try folder() }
        } catch {
            throw .writeFailed(file: captureFolderName, status: error.captureStatus)
        }
    }
}

extension SessionFileError {
    /// The write-error status of a track whose `TakeFiles.folder` threw: ENOENT when the package
    /// left its path, the errno of a read or a write, else EIO (a lock or package error on a disk
    /// that is there).
    var captureStatus: Int32 {
        switch self {
        case .packageMoved: ENOENT
        case .readFailed(let errno), .writeFailed(_, let errno), .unreadableItem(_, let errno): errno
        default: EIO
        }
    }
}
