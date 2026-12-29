import DirigibleCore
import Foundation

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

/// The tags after the audio that the write left as they are.
public enum EndTag: Hashable, Sendable { case id3v1, ape }

/// What the user must read after a write.
public struct TagWriteReport: Hashable, Sendable {
    public let endTags: Set<EndTag>
    /// The titles that the episode title replaced (`ID3FileTag.replacedTitles`).
    public let replacedTitles: [String?]
    /// The track numbers that the episode number replaced (`ID3FileTag.replacedNumbers`).
    public let replacedNumbers: [String?]
}

/// Writes the tags of `episode` to the MP3 at `url`, and copies each byte after the old tag. `url` is
/// the file itself: a symbolic link is refused, so the caller resolves it before its checks. The new
/// file replaces the old one in one rename, so a stop or a fault leaves the old one whole. It calls
/// `package` only for an episode with artwork. It reads `isCancelled` before each block of 1 MiB, and
/// for the last time before the rename.
///
/// Thread rule: call it off the main actor. The call blocks its thread until it returns.
public func writeTags(
    _ episode: Episode, toMP3 url: URL, package: () throws(SessionFileError) -> URL, isCancelled: () -> Bool
) throws(TagWriteError) -> TagWriteReport {
    try writeTags(episode, toMP3: url, package: package, isCancelled: isCancelled, beforeMove: {})
}

/// `writeTags` with a hook for a test. It runs after the flush of the new file and before the last checks.
func writeTags(
    _ episode: Episode, toMP3 url: URL, package: () throws(SessionFileError) -> URL, isCancelled: () -> Bool,
    beforeMove: () -> Void
) throws(TagWriteError) -> TagWriteReport {
    guard !episode.isEmpty else { throw .noFields }
    guard sourceIsDownloaded(url) else { throw .notDownloaded }
    var source = open(url.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
    guard source >= 0 else { throw errno == EISDIR ? .notMP3 : .file(errno: errno) }
    defer { if source >= 0 { close(source) } }
    var info = stat()
    guard fstat(source, &info) == 0 else { throw .file(errno: errno) }
    guard info.st_mode & S_IFMT == S_IFREG else { throw .notMP3 }
    // The rename needs the right to delete. The temporary file gets the ACL of the file, so an ACL that
    // denies the delete would keep that file too.
    guard access(url.path, _DELETE_OK) == 0 else { throw .file(errno: errno) }

    let size = Int(info.st_size)
    func read(_ offset: Int, _ count: Int) throws(TagWriteError) -> [UInt8] {
        try readBytes(source, at: offset, count: count)
    }
    let old = try ID3FileTag(fileSize: size, read: read)
    guard try hasMP3Audio(from: old.audioStart, fileSize: size, read: read) else { throw .notMP3 }
    let report = TagWriteReport(
        endTags: try endTags(from: old.audioStart, fileSize: size, read: read),
        replacedTitles: old.replacedTitles(by: episode), replacedNumbers: old.replacedNumbers(by: episode))
    let artwork: Data?
    do throws(ExportError) { artwork = try readArtwork(of: episode, package: package) } catch {
        if case .artworkMissing(let path) = error { throw .artworkMissing(path) }
        throw .packageUnavailable
    }
    let tag = try old.merged(with: episode, artwork: artwork)
    if isCancelled() { throw .cancelled }

    removeExportLeftovers(of: url)
    let folder = url.deletingLastPathComponent()
    let temporary = folder.appending(path: "\(leftoverPrefix(url))\(UUID().uuidString).tmp").path
    let (target, code) = openExportTemporary(temporary)
    guard target >= 0 else { throw .file(errno: code) }
    // The unlink runs before the close, so no sweep sees the file with no lock.
    defer { close(target) }
    defer { unlink(temporary) }
    try writeBytes(tag, to: target)
    var at = old.audioStart
    while at < size {
        if isCancelled() { throw .cancelled }
        let block = try read(at, min(1 << 20, size - at))
        try writeBytes(block, to: target)
        at += block.count
    }
    try copyAttributes(from: source, to: target, created: info.st_birthtimespec)
    // No later step reads the old file.
    close(source)
    source = -1
    if let code = fullFlush(target) { throw .file(errno: code) }

    beforeMove()
    if isCancelled() { throw .cancelled }
    var now = stat()
    guard lstat(url.path, &now) == 0, now.st_dev == info.st_dev, now.st_ino == info.st_ino,
        now.st_size == info.st_size, now.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
        now.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
    else { throw .changed }
    guard rename(temporary, url.path) == 0 else { throw .file(errno: errno) }
    // The file is at the path now. A volume that refuses the flush does not undo the move.
    _ = fullFlush(path: folder.path)
    return report
}

/// Copies the extended attributes, the mode, the creation date, and the ACL, and sets the modification
/// date to now. The ACL is last, because it can deny a change of the others. A volume that does not have
/// one of them gives ENOTSUP, which is no failure.
private func copyAttributes(from source: Int32, to target: Int32, created: timespec) throws(TagWriteError) {
    func copy(_ part: Int32) throws(TagWriteError) {
        guard fcopyfile(source, target, nil, copyfile_flags_t(part)) == 0 || errno == ENOTSUP else {
            throw .file(errno: errno)
        }
    }
    try copy(COPYFILE_XATTR)
    try copy(COPYFILE_STAT)
    let times = [
        timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), timespec(tv_sec: 0, tv_nsec: Int(UTIME_NOW)),
    ]
    guard futimens(target, times) == 0 else { throw .file(errno: errno) }
    // COPYFILE_STAT does not copy the creation date.
    var (list, date) = (attrlist(), created)
    list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    list.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
    guard fsetattrlist(target, &list, &date, MemoryLayout<timespec>.size, 0) == 0 || errno == ENOTSUP else {
        throw .file(errno: errno)
    }
    try copy(COPYFILE_ACL)
}

/// True when, after any zero bytes, two MPEG Layer III frames follow each other, or one frame ends the
/// file.
private func hasMP3Audio(
    from start: Int, fileSize: Int, read: (Int, Int) throws(TagWriteError) -> [UInt8]
) throws(TagWriteError) -> Bool {
    var at = start
    while at < fileSize {
        let block = try read(at, min(65_536, fileSize - at))
        let zeros = block.firstIndex { $0 != 0 } ?? block.count
        at += zeros
        if zeros < block.count { break }
    }
    guard fileSize - at >= 4, let length = mp3FrameLength(try read(at, 4)) else { return false }
    let next = at + length
    if next == fileSize { return true }
    guard fileSize - next >= 4 else { return false }
    return mp3FrameLength(try read(next, 4)) != nil
}

/// The bytes of the MPEG Layer III frame with this 4-byte header. Nil for another header, and for the
/// free bit rate, whose header does not give the length.
private func mp3FrameLength(_ header: [UInt8]) -> Int? {
    guard header[0] == 0xFF, header[1] & 0xE0 == 0xE0, header[1] & 0x06 == 0x02 else { return nil }
    let version = Int(header[1] >> 3 & 3)
    let (bitRate, sampleRate, padding) = (Int(header[2] >> 4), Int(header[2] >> 2 & 3), Int(header[2] >> 1 & 1))
    guard version != 1, (1...14).contains(bitRate), sampleRate != 3 else { return nil }
    let isMPEG1 = version == 3
    let kilobits =
        isMPEG1
        ? [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        : [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
    // MPEG-2 has half the rates of MPEG-1, and MPEG-2.5 a quarter.
    let hertz = [44_100, 48_000, 32_000][sampleRate] / (isMPEG1 ? 1 : version == 2 ? 2 : 4)
    return (isMPEG1 ? 144_000 : 72_000) * kilobits[bitRate - 1] / hertz + padding
}

/// The ID3v1 tag in the last 128 bytes of the file, and the APE tag that ends before it.
private func endTags(
    from audioStart: Int, fileSize: Int, read: (Int, Int) throws(TagWriteError) -> [UInt8]
) throws(TagWriteError) -> Set<EndTag> {
    var (end, found) = (fileSize, Set<EndTag>())
    if end - audioStart >= 128, try read(end - 128, 3) == Array("TAG".utf8) {
        found.insert(.id3v1)
        end -= 128
    }
    if end - audioStart >= 32, try read(end - 32, 8) == Array("APETAGEX".utf8) { found.insert(.ape) }
    return found
}

/// `count` bytes at `offset`. `.changed` when the file ends before them.
private func readBytes(_ descriptor: Int32, at offset: Int, count: Int) throws(TagWriteError) -> [UInt8] {
    var failure: Int32?
    let bytes = [UInt8](unsafeUninitializedCapacity: count) { buffer, filled in
        while filled < count {
            let got = pread(descriptor, buffer.baseAddress! + filled, count - filled, off_t(offset + filled))
            if got < 0 { failure = errno }
            guard got > 0 else { return }
            filled += got
        }
    }
    if let failure { throw .file(errno: failure) }
    guard bytes.count == count else { throw .changed }
    return bytes
}

/// Writes `bytes` at the file position. A short write writes the rest.
private func writeBytes(_ bytes: [UInt8], to descriptor: Int32) throws(TagWriteError) {
    var done = 0
    while done < bytes.count {
        let result = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress! + done, bytes.count - done) }
        guard result >= 0 else { throw .file(errno: errno) }
        done += result
    }
}
