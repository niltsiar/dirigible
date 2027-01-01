import Foundation

public enum SessionFileError: Error, Hashable, Sendable {
    case malformedXML
    case unsupportedVersion(Int)
    case invalidChannelCount(Int)
    case missingAttribute(element: String, attribute: String)
    case invalidValue(element: String, attribute: String)
    /// The file breaks a rule of the model, for example a clip whose file does not exist.
    case invalidSession(SessionError)
    /// The POSIX error code, so the app can tell a missing file (ENOENT) or a full disk (ENOSPC).
    case readFailed(errno: Int32)
    case writeFailed(step: String, errno: Int32)
    /// The written XML does not read back as the same session. The old file stays. This is a
    /// bug in the model, not a user error.
    /// Holds the reader error, or nil when the XML reads back as a different session.
    indirect case wouldNotReadBack(SessionFileError?)
    /// Another holder has the package lock (decision 0012).
    case locked
    /// The package that the lock holds is no longer on its volume: it moved to another volume or
    /// was deleted (decision 0014). Nothing was written.
    case packageMoved
    /// `Session.create` found a file or a folder at the path. Nothing changed.
    case exists
    /// An item of the package, named by its path in the package, is a link or is not of its kind, as
    /// `checkItems(of:)` and `PackageLock` check it. The package did not change, except that an open
    /// can make an empty `.lock`.
    case unsafeItem(String)
    /// `checkItems(of:)` cannot read or list an item of the package, named by its path in the
    /// package. The open stops, because an entry that it cannot see can break the item rule.
    case unreadableItem(String, errno: Int32)
}

/// The POSIX code under a Foundation file error, or EIO when there is none.
func posixCode(of error: any Error) -> Int32 {
    let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
    guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return EIO }
    return Int32(underlying.code)
}

let sessionNamespace = "https://github.com/niltsiar/dirigible/session"
/// The folder of the clip files in a package (decision 0003).
package let clipsFolderName = "Clips"
/// The name in `Clips/` of the WAV of `stem` until its rename. An import and a finalize write it.
package func temporaryWAV(of stem: String) -> String { ".\(stem).wav.tmp" }
/// True for a name that `temporaryWAV(of:)` gives. `removeTemporaryFiles` deletes such a file.
package func isTemporaryWAV(_ name: String) -> Bool { name.hasPrefix(".") && name.hasSuffix(".wav.tmp") }
/// The folder of the episode artwork in a package (decision 0045).
package let artworkFolderName = "Artwork"
/// The name in `Artwork/` of the image of `name` until its rename.
package func temporaryArtwork(of name: ArtworkName) -> String { ".\(name.name).tmp" }
/// The newest `session.xml` version that this build reads (decision 0024). A save writes
/// `Session.fileVersion`.
package let sessionVersion = rangeSessionVersion
/// The `session.xml` version of a pre-roll `<recording>` (decision 0070 **Format**): the next free
/// number on main at the land.
package let preRollSessionVersion = 15
/// The `session.xml` version of `follow="true"` on a track (decision 0073).
package let followSessionVersion = 16
/// The `session.xml` version of a ride layer (`<rides>`, decision 0060 Amended): the next free number
/// on main at the land.
package let rideSessionVersion = 17
/// The `session.xml` version of a voice match (`<match>` in `<track>`, decision 0074 D4): the next free
/// number on main at the land.
package let matchSessionVersion = 18
/// The `session.xml` version of a drift link (`<drift>` in `<file>`, decision 0077 D4): the next free
/// number on main at the land.
package let driftSessionVersion = 19
/// The `session.xml` version of `<exportPresets>` (decision 0080): the next free number on main at
/// the land.
package let presetSessionVersion = 20
/// The `session.xml` version of `<bins>` (F22): the next free number on main at the land.
package let binSessionVersion = 21
/// The `session.xml` version of `archive="flac"` on `<session>` (decision 0072): the next free number on
/// main at the slice start.
package let archiveSessionVersion = 22
/// The `session.xml` version of a track EQ (`<eq>` in `<track>`, decision 0083 D6): the next free number
/// on main at the land.
package let eqSessionVersion = 23
/// The `session.xml` version of a track compressor (`<compressor>` in `<track>`, decision 0084 D6): the
/// next free number on main at the land.
package let compressorSessionVersion = 24
/// The `session.xml` version of a track pan (`pan` on `<track>`, decision 0085 D7): the next free number
/// on main at the land. The law of D2 defines its pan value, so a law change needs a new version.
package let panSessionVersion = 25
/// The `session.xml` version of a track de-ess (`<deess>` in `<track>`, decision 0086): the next free
/// number on main at the land.
package let deessSessionVersion = 26
/// The `session.xml` version of a debleed origin (`<debleed>` in `<origin>`, decision 0087 D7): the
/// next free number on main at the build.
package let debleedSessionVersion = 27
/// The `session.xml` version of a track noise gate (`<noisegate>` in `<track>`, decision 0088 D8): the
/// next free number on main at the build.
package let noiseGateSessionVersion = 28
/// The `session.xml` version of the `composer` of an `<episode>` (decision 0045): the next free number on
/// main at the build.
package let composerSessionVersion = 29
/// The `session.xml` version of a passage (`<passages>`, and `passage` and `at` on `<clip>`, decision
/// 0090): the next free number on main at the land.
package let passageSessionVersion = 30
/// The `session.xml` version of the range of a `<recording>` (`rangeEnd` and `rangeLength`, decision 0003): the
/// next free number on main at the land.
package let rangeSessionVersion = 31

extension Session {
    /// Writes `session.xml` in the package, and makes the package and its `Clips/` folder if
    /// they do not exist. The new transcript files go first (decision 0055). The old file stays
    /// until the new file is complete and on the disk.
    public func write(to package: URL) throws(SessionFileError) {
        let data = try checkedData()
        let isNew = !FileManager.default.fileExists(atPath: package.path)
        do {
            try FileManager.default.createDirectory(
                at: package.appending(path: clipsFolderName), withIntermediateDirectories: true)
        } catch {
            throw .writeFailed(step: "createDirectory", errno: posixCode(of: error))
        }
        try writeTranscriptFiles(in: package)
        try replaceDurably(package.appending(path: "session.xml"), with: data)
        // A new package is an entry in its parent folder, which a power loss can lose too.
        if isNew { try openAndFlush(package.deletingLastPathComponent().path) }
    }

    /// Makes a new package with an empty session (decision 0014): `mkdir` of the package, the
    /// write, then a flush of the parent folder. Throws `.exists` when anything is at the path.
    /// A failure after `mkdir` removes the new folder, so the path has a complete package or
    /// nothing.
    public static func create(at package: URL, sampleRate: Int) throws(SessionFileError) {
        guard mkdir(package.path, 0o755) == 0 else { throw errno == EEXIST ? .exists : posixError("mkdir") }
        do throws(SessionFileError) {
            // `write(to:)` flushes the parent only when it makes the package folder.
            try Session(sampleRate: sampleRate).write(to: package)
            if let code = fullFlush(path: package.deletingLastPathComponent().path) {
                throw .writeFailed(step: "flushParent", errno: code)
            }
        } catch {
            try? FileManager.default.removeItem(at: package)
            throw error
        }
    }

    /// The write of a lock holder (decision 0014): writes `session.xml` in the package that `lock`
    /// holds now, which a rename can have moved, and returns that package path. It never makes the
    /// package folder, so a stale path gets no new package. Throws `.packageMoved` when the package
    /// left its volume. Before the replace, it keeps a backup of the old file in `Backups/` when
    /// one is due (decision 0043).
    @discardableResult
    public func write(under lock: PackageLock) throws(SessionFileError) -> URL {
        try write(under: lock, backups: .standard)
    }

    @discardableResult
    package func write(under lock: PackageLock, backups: BackupPolicy) throws(SessionFileError) -> URL {
        let data = try checkedData()
        let package = try lock.package()
        let clips = package.appending(path: clipsFolderName)
        guard mkdir(clips.path, 0o755) == 0 || errno == EEXIST else { throw posixError("createDirectory") }
        try writeTranscriptFiles(in: package)
        // A backup fault never fails the save.
        try? backups.keepIfDue(in: package, newSize: Int64(data.count))
        lock.noteSaving(data)
        try replaceDurably(package.appending(path: "session.xml"), with: data)
        lock.noteSaved(data)
        return package
    }

    /// The XML of the session with no empty passage. A file that does not read back would lock the user out of the
    /// session, so it throws `.wouldNotReadBack` then. The read-back takes the words of each
    /// transcript from this session by file name, with the checks of an open. A word that breaks a
    /// rule of the import gives that rule as the cause.
    func checkedData() throws(SessionFileError) -> Data {
        for words in transcripts.values.compactMap(\.words) {
            do throws(SessionError) { try checkWords(words) } catch { throw .wouldNotReadBack(.invalidSession(error)) }
        }
        let clean = withoutEmptyPassages
        let data = clean.xmlDocument().xmlData(options: .nodePrettyPrint)
        var readBack: Session
        do throws(SessionFileError) {
            readBack = try Session(xml: data)
        } catch {
            throw .wouldNotReadBack(error)
        }
        readBack.resolveTranscripts { read in
            transcripts[read.id].flatMap { $0.file == read.file ? $0.words : nil }
        }
        readBack.shareRides(of: self)
        guard readBack == clean else { throw .wouldNotReadBack(nil) }
        return data
    }

    /// Deletes the leftover temporary files of a crash: the `.session.xml.<UUID>.tmp` files of a
    /// save, of a backup, and of a transcript file, each `Clips/.<stem>.wav.tmp` of an import or a
    /// finalize and each `Clips/.<name>.archive-<UUID>.tmp` of an archive job (decision 0072) that no
    /// file of the pool names, each `Artwork/.<name>.tmp` of an artwork import, and each
    /// `.debleed-<UUID>.tmp` scratch folder of a debleed render with its files (decision 0087). Call
    /// it only under the package lock: without the lock it can delete the file of a save, an import,
    /// a finalize, or a render in progress. While `lock` is held, it also deletes a 0-byte WAV beside
    /// its FLAC with bytes, or the reverse: on exFAT, a crash in the rename of an archive job leaves
    /// one. A pair whose FLAC is the file of another pool entry stays.
    public func removeTemporaryFiles(in package: URL, under lock: PackageLock? = nil) {
        func names(_ folder: URL) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        }
        for folder in [package, Backup.folder(of: package), package.appending(path: transcriptsFolderName)] {
            for name in names(folder) where isTemporaryName(name) { unlink(folder.appending(path: name).path) }
        }
        for name in names(package) where isDebleedScratch(name) {
            try? FileManager.default.removeItem(at: package.appending(path: name))
        }
        func key(_ path: String) -> String {
            path.split(separator: "/").filter { $0 != "." }.joined(separator: "/").lowercased()
        }
        let pool = Set(files.values.map { key($0.path) })
        let clips = package.appending(path: clipsFolderName)
        for name in names(clips)
        where (isTemporaryWAV(name) || isArchiveTemporary(name)) && !pool.contains(name.lowercased()) {
            unlink(clips.appending(path: name).path)
        }
        if lock?.isHeld == true {
            for wav in Set(names(clips) + files.values.map(\.path)) {
                guard let flac = archivedPath(of: wav), !pool.contains(key(flac)) else { continue }
                let (wavPath, flacPath) = (clips.appending(path: wav).path, clips.appending(path: flac).path)
                guard let wavSize = regularFileSize(wavPath), let flacSize = regularFileSize(flacPath),
                    (wavSize == 0) != (flacSize == 0)
                else { continue }
                unlink(wavSize == 0 ? wavPath : flacPath)
            }
        }
        let artwork = package.appending(path: artworkFolderName)
        for name in names(artwork) where name.hasPrefix(".") && name.hasSuffix(".tmp") {
            unlink(artwork.appending(path: name).path)
        }
    }
}

/// The byte size of the regular file at `path`, with no follow of a link, or nil for no such file.
private func regularFileSize(_ path: String) -> off_t? {
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    return info.st_size
}

/// Replaces `target` so that a crash or a power loss leaves the old file or the new file, never
/// a part: write a temporary file, flush it to the disk, rename it, then flush the folder.
func replaceDurably(_ target: URL, with data: Data, flush: (Int32) -> Int32? = fullFlush) throws(SessionFileError) {
    let folder = target.deletingLastPathComponent()
    // One name per save, so two saves that overlap never write into the same file.
    let temporary = folder.appending(path: temporaryName(UUID()))

    do throws(SessionFileError) {
        try writeAndFlush(data, to: temporary.path, flush: flush)
        guard rename(temporary.path, target.path) == 0 else { throw posixError("rename") }
    } catch {
        unlink(temporary.path)
        throw error
    }
    try openAndFlush(folder.path, flush: flush)
}

private func temporaryName(_ uuid: UUID) -> String { ".session.xml.\(uuid.uuidString).tmp" }

/// The name of the scratch folder of a debleed render in the package (decision 0087 choice 3).
package func debleedScratchName(_ uuid: UUID) -> String { ".debleed-\(uuid.uuidString).tmp" }

private func isDebleedScratch(_ name: String) -> Bool {
    guard let match = name.wholeMatch(of: /\.debleed-(.+)\.tmp/), let uuid = UUID(uuidString: String(match.1))
    else { return false }
    return name == debleedScratchName(uuid)
}

private func isTemporaryName(_ name: String) -> Bool {
    guard let match = name.wholeMatch(of: /\.session\.xml\.(.+)\.tmp/), let uuid = UUID(uuidString: String(match.1))
    else { return false }
    return name == temporaryName(uuid)
}

private func writeAndFlush(_ data: Data, to path: String, flush: (Int32) -> Int32?) throws(SessionFileError) {
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
    guard descriptor >= 0 else { throw posixError("open") }
    defer { close(descriptor) }
    // write() can return a short count; the next call then gives the real error, such as ENOSPC.
    let failure: Int32? = data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let written = write(descriptor, bytes.baseAddress.map { $0 + offset }, bytes.count - offset)
            if written >= 0 {
                offset += written
            } else if errno != EINTR {
                return errno
            }
        }
        return nil
    }
    if let failure { throw .writeFailed(step: "write", errno: failure) }
    if let code = flush(descriptor) { throw .writeFailed(step: "fsync", errno: code) }
}

private func openAndFlush(_ path: String, flush: (Int32) -> Int32? = fullFlush) throws(SessionFileError) {
    let descriptor = open(path, O_RDONLY)
    guard descriptor >= 0 else { throw posixError("open") }
    defer { close(descriptor) }
    if let code = flush(descriptor) { throw .writeFailed(step: "fsync", errno: code) }
}

/// `F_FULLFSYNC` asks the drive to empty its cache. Some volumes (SMB, some external drives)
/// refuse it; then `fsync` is the best flush that they give. Returns the errno, or nil.
package func fullFlush(_ descriptor: Int32) -> Int32? {
    if fcntl(descriptor, F_FULLFSYNC) == 0 { return nil }
    return fsync(descriptor) == 0 ? nil : errno
}

/// Opens the file or folder at `path` for reading and flushes it. Returns the errno, or nil.
package func fullFlush(path: String) -> Int32? {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { return errno }
    defer { close(descriptor) }
    return fullFlush(descriptor)
}

private func posixError(_ call: String) -> SessionFileError {
    .writeFailed(step: call, errno: errno)
}
