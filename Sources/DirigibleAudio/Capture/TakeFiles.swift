import DirigibleCore
import Foundation

/// The take of a device writer: its number, and the `Capture/` folder when a segment opens. The
/// package can move during a take (decision 0014), so the folder is a closure.
struct TakeFiles: Sendable {
    let take: Int
    let folder: @Sendable () throws(SessionFileError) -> URL
}

extension SessionFileError {
    /// The write-error status of a track whose `TakeFiles.folder` threw: the errno of a read or a
    /// write, else ENOENT (the package left its volume).
    var captureStatus: Int32 {
        switch self {
        case .readFailed(let errno), .writeFailed(_, let errno): errno
        default: ENOENT
        }
    }
}
