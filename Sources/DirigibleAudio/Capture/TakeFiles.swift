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

    /// The flush check of the package: `folder()`, with its error as a write error.
    func checkFolder() throws(CaptureError) {
        do throws(SessionFileError) {
            _ = try folder()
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
