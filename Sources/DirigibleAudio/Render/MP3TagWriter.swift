/// A refused, stopped, or failed write of tags. The file at the path did not change.
public enum TagWriteError: Error, Hashable, Sendable {
    /// The episode has no field with a value.
    case noFields
    case notMP3
    /// The ID3v2 version of the tag, not 3 or 4.
    case versionNotSupported(Int)
    case damagedTag
    case tagTooLarge
    /// The path of the artwork in the package.
    case artworkMissing(String)
    /// The data of the iCloud file is not on this Mac.
    case notDownloaded
    /// The package left its volume, so its artwork is not readable.
    case packageUnavailable
    /// Another app changed or replaced the file during the copy.
    case changed
    case cancelled
    /// The step could not run on the file or its folder: a full disk, a read-only or a locked file.
    case file(errno: Int32)
}
