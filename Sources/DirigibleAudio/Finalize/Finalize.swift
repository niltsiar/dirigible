import AVFoundation
import DirigibleCore
import Foundation

/// Only faults that can go away (decision 0012). The take stays pending and a retry can succeed.
public enum FinalizeError: Error, Hashable, Sendable {
    /// `Capture/`, a listed CAF that is gone (ENOENT), a take anchor, or a WAV read-back does not
    /// open or read (for example EACCES, EIO, EMFILE). A read that fails with an errno (from the
    /// error, or else from a POSIX read of the file: `ioErrno`) is this case, not a bad file.
    case readFailed(file: String, errno: Int32)
    /// The CAF or the sidecar of `segment` does not open or read, with an errno other than ENOENT
    /// (decision 0021). The take stays pending, unless the user leaves the unreadable segments
    /// (`leavingUnreadable`); then only this segment stays unplaced.
    case segmentUnreadable(SegmentName, file: String, errno: Int32)
    /// `Clips/` or a WAV cannot be made, written, flushed, closed, or renamed. A status of 1 to
    /// `ELAST` is an errno (for example ENOSPC, EACCES, EISDIR), and each other one is of Core Audio.
    case writeFailed(file: String, status: Int32)
}

/// Why one segment stays unplaced (decision 0021). The take finalize does not throw it: the other
/// segments are placed and the take ends. A placement (`Studio.place`) throws it.
public enum SegmentFault: Error, Hashable, Sendable {
    /// The segment is placed, is in the pending take, or has no CAF with audio.
    case notUnplaced
    /// No take anchor gives the track or the start, and the call does not give them.
    case noAlignment
    /// A newer build of Dirigible wrote the take anchor with format `version` (decision 0024),
    /// and the call does not give the track and the start.
    case newerAnchor(version: Int)
    /// The sidecar is missing or refused, so the timing of the segment is not known.
    case noSidecar
    /// A newer build of Dirigible wrote the sidecar with format `version` (decision 0024). The
    /// sidecar and the CAF do not change, so that build can place the segment.
    case newerSidecar(version: Int)
    /// The CAF has no frames, is not a CAF, does not match its sidecar, or does not convert whole.
    case badAudio
    /// This pool file has the path of the WAV of the segment, so the finalize does not write it.
    case wavInUse(FileID)
    /// The session refuses the capture, the file, or the clip.
    case session(SessionError)
}

/// A test seam: `before` runs before the read of block `block` (0-based) of one segment or of one
/// run of a clip render, and an error that it throws is the read error. Only tests make one.
package struct ReadFault: Sendable {
    var stem: String
    var block: Int
    var before: @Sendable () throws -> Void
}

/// Reads every segment of `session.recording` in `Capture/`, writes each WAV to `Clips/`, and
/// returns the session with the captures, files, and clips added and `recording` removed. It
/// never writes `session.xml`. A second run overwrites the WAVs of the first.
///
/// A fault of one segment skips that segment: its capture, file, and clip are not added, and it
/// stays unplaced. Only a fault that can go away throws, and then nothing is placed. With
/// `leavingUnreadable`, a `.segmentUnreadable` segment is skipped too (decision 0021). Each segment
/// is read and converted in blocks, so the memory does not grow with the take length. Each WAV and
/// then `Clips/` are flushed before it returns, so the save never points to a WAV that is not on
/// the disk; a flush error throws. Last, it writes the take anchor (`TakeAnchor`), the only record
/// of the track and the start of each segment after the save removes `recording`; a fault of that
/// write throws too. An anchor of a newer version keeps its bytes (decision 0024 P4).
///
/// `takeMarkers` are the markers that the user added at the record head: no take moves them.
/// It calls `replaced` with the range of a take of free length that moved the later audio: the take
/// replaces all of it, also when it is shorter. It calls `lostReading` with each track whose old audio is in no reading
/// after a take over a range (decision 0090).
func finalizeTake(
    of session: Session, in package: URL, leavingUnreadable: Bool = false, readFault: ReadFault? = nil,
    blockFrames: Int = 65_536, takeMarkers: Set<MarkerID> = [], replaced: (Range<Frames>) -> Void = { _ in },
    lostReading: (TrackID) -> Void = { _ in }
) throws(FinalizeError) -> Session {
    guard let recording = session.recording else { return session }
    // `mkdir Capture/` comes before the save of <recording>, so a missing folder is a package
    // that moved or lost it (decision 0014), not a take with no audio.
    if openErrno(package.appending(path: captureFolderName).path) == ENOENT {
        throw .readFailed(file: captureFolderName, errno: ENOENT)
    }
    // Before the segment loop, so an anchor that does not read stops the take before any WAV.
    let anchor = try TakeAnchor.read(take: recording.take, in: package)
    var result = session
    var wholeClips: [(track: TrackID, clip: Clip)] = []
    for name in try captureSegments(in: package)
    where name.take == recording.take && name.arm <= recording.armedTracks.count {
        let segment = SegmentFinalize(
            name: name, target: .aligned(recording, track: recording.armedTracks[name.arm - 1]), package: package,
            readFault: readFault, blockFrames: blockFrames)
        do {
            if case .success(let placed) = try segment.place(on: result) {
                result = placed.session
                if let clip = placed.wholeClip { wholeClips.append((segment.target.track, clip)) }
            }
        } catch .segmentUnreadable where leavingUnreadable {
            continue  // The user chose to end the take without it; it stays unplaced (decision 0021).
        }
    }
    if let range = recording.range {
        var move: Frames?
        if let free = freeRangeTake(
            recording, clips: wholeClips, fixed: result, before: session, keeping: takeMarkers, in: package)
        {
            (result, move) = (free.session, free.move)
            replaced(recording.playheadFrame..<range.end)
        }
        for (index, track) in recording.armedTracks.enumerated() {
            result = joinRangeTake(
                recording, arm: index + 1, on: track, of: result, before: session, move: move, in: package,
                lostReading: lostReading)
        }
    }
    let clips = package.appending(path: clipsFolderName)
    if result.files.count > session.files.count, let code = fullFlush(path: clips.path) {
        throw .writeFailed(file: clipsFolderName, status: code)
    }
    // After every throw of the loop, so a take that stays pending has no anchor (decision 0021).
    switch anchor {
    case .failure?: break  // A newer build wrote it (decision 0024 P4).
    case .success?, nil: try TakeAnchor.write(recording, in: package)
    }
    try? result.setRecording(nil)  // Removing the recording never throws.
    return result
}

/// The per-segment finalize of one segment to `target`, then the flush of `Clips/` (decision
/// 0021). Returns the session with the capture, the file, and the clip of the segment added, or
/// the fault that keeps it unplaced. At the recorded time of a take over a range, it joins the clip as
/// the finalize does for a fixed length, and `lostReading` is that of `finalizeTake`. It never writes
/// `session.xml`.
func placeSegment(
    _ name: SegmentName, to target: Target, of session: Session, in package: URL, readFault: ReadFault? = nil,
    lostReading: (TrackID) -> Void = { _ in }
) throws(FinalizeError) -> Result<Session, SegmentFault> {
    let result = try SegmentFinalize(
        name: name, target: target, package: package, readFault: readFault, blockFrames: 65_536
    ).place(on: session)
    if case .success = result, let code = fullFlush(path: package.appending(path: clipsFolderName).path) {
        throw .writeFailed(file: clipsFolderName, status: code)
    }
    return result.map { placed in
        guard case .aligned(let recording, let track) = target else { return placed.session }
        return joinRangeTake(
            recording, arm: name.arm, on: track, of: placed.session, before: session, move: nil, in: package,
            lostReading: lostReading)
    }
}

/// The format version of the sidecar of `segment` when a newer build of Dirigible wrote it
/// (decision 0024), else nil. The `take finalize` warning gives it.
public func newerSidecarVersion(of segment: SegmentName, in package: URL) -> Int? {
    guard let data = try? readPackageFile("\(captureFolderName)/\(segment.sidecarName)", in: package) else {
        return nil
    }
    do {
        _ = try Sidecar.decode(data)
        return nil
    } catch {
        return error.version
    }
}

/// The segments of the CAFs in `Capture/` that have frames or do not open, and the WAV-backed
/// segments (decision 0071): the disk fact under the unplaced list (decision 0012). In name order.
/// It reads files, so call it off the main actor.
func segmentsWithAudio(in package: URL) -> [SegmentName] { scanSegments(in: package).withAudio }

/// `segmentsWithAudio`, and the segments whose CAF is not audio: they can never place, so they do
/// not block a ripple (decision 0037). As `SegmentFinalize.place` tells them, a CAF that opens and
/// reads whole but that AVAudioFile refuses is not audio (`badAudio`). A CAF that does not open
/// (mode 000 gives open() EACCES and AVAudioFile -54) or that a read errno stops can place later,
/// so it still blocks. A segment with audio is also a WAV-backed segment (`wavBackedSegments`).
func scanSegments(in package: URL) -> (withAudio: [SegmentName], notAudio: Set<SegmentName>) {
    var notAudio: Set<SegmentName> = []
    let withCAF = ((try? captureSegments(in: package)) ?? []).filter { name in
        let url = package.appending(path: "\(captureFolderName)/\(name.cafName)")
        do {
            return try AVAudioFile(forReading: url).length > 0
        } catch {
            if isNotAudio(url, error) { notAudio.insert(name) }
            return true
        }
    }
    return ((withCAF + wavBackedSegments(in: package)).sorted(), notAudio)
}

/// The segments whose CAF is gone and whose WAV is in `Clips/`, with a finalize record in the
/// sidecar (decision 0071): the WAV is the only copy of the audio. The WAV is the name that
/// `poolFileName` gives for `<stem>.wav`, so the FLAC of an archived take counts (decision 0072).
/// In name order. A stem WAV with no CAF and no record is not one.
func wavBackedSegments(in package: URL) -> [SegmentName] {
    soleCopySegments(in: package) { poolFileName(path: "\($0.stem).wav", in: package).name }
}

/// The segments whose CAF is gone and whose clip file `clip(segment)` (relative to the package)
/// is there, with a finalize record in the sidecar. In name order. The unarchive finds the FLAC of
/// a WAV-backed segment with its FLAC name (decision 0072).
func soleCopySegments(in package: URL, clip: (SegmentName) -> String) -> [SegmentName] {
    let folder = package.appending(path: captureFolderName)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
    let files = Set(names)
    return names.filter { $0.hasSuffix(".sidecar") }.compactMap(SegmentName.init(fileName:)).filter { name in
        guard !files.contains(name.cafName),
            FileManager.default.fileExists(atPath: package.appending(path: clip(name)).path)
        else { return false }
        return (try? readPackageFile("\(captureFolderName)/\(name.sidecarName)", in: package))
            .flatMap { try? Sidecar.decode($0) }?.finalized != nil
    }.sorted()
}

/// The `Clips/` paths of the take WAVs that can be the only copy of the audio, so the prune does not
/// move one as a stray WAV (decision 0071). Each WAV of `wavBackedSegments` is one, also when a pool
/// file names it or the file is its FLAC. A WAV in `Clips/`, its name in any case, is also one when
/// its CAF does not open or has no frames (as `scanSegments` reads it), or when its CAF is gone and
/// the open of its sidecar does not give ENOENT.
package func soleCopyWAVs(in package: URL) -> Set<String> {
    let capture = package.appending(path: captureFolderName)
    let clips = package.appending(path: clipsFolderName)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: clips.path)) ?? []
    let possible = names.map { $0.lowercased() }.filter { $0.hasSuffix(".wav") }
        .compactMap(SegmentName.init(fileName:))
        .filter { name in
            let caf = capture.appending(path: name.cafName)
            return switch openErrno(caf.path) {
            case nil: (try? AVAudioFile(forReading: caf).length > 0) != true
            case ENOENT: openErrno(capture.appending(path: name.sidecarName).path) != ENOENT
            default: true
            }
        }
    return Set((wavBackedSegments(in: package) + possible).map { "\($0.stem).wav" })
}

/// True when the file at `url` opens and reads whole: the refusal `error` of AVAudioFile is then
/// a format fault, not a disk fault.
private func isNotAudio(_ url: URL, _ error: any Error) -> Bool {
    let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    return ioErrno(of: error, file: descriptor) == nil
}

/// The `segments` whose take is not the pending take and that no file of the session refers to.
/// In the order of `segments`. No file I/O, so a caller can derive it on each read.
func unplacedSegments(_ segments: [SegmentName], session: Session) -> [SegmentName] {
    let referenced = Set(session.files.values.compactMap(\.capture))
    return segments.filter { $0.take != session.recording?.take && !referenced.contains(CaptureID($0.stem)) }
}

/// True when a ripple must not move the timeline (decision 0037): the session has a pending
/// take, or a take is split. A take is split when one of its `segments` is unplaced and a file of
/// the session refers to another segment of that take. A pending take places at its take anchor,
/// and a split take places its rest at its old frames, so a ripple breaks their sync. A wholly
/// unplaced take moves as one unit, so it does not block. No file I/O.
func rippleBlocked(segments: [SegmentName], session: Session) -> Bool {
    if session.recording != nil { return true }
    let placedTakes = Set(
        session.files.values.compactMap { $0.capture.flatMap { SegmentName(stem: $0.rawValue)?.take } })
    return unplacedSegments(segments, session: session).contains { placedTakes.contains($0.take) }
}

/// `rippleBlocked(segments:session:)` with the segments of one scan of `Capture/` at the call. A
/// segment whose CAF opens but is not audio can never place, so it does not block. The scan reads
/// files, so call it off the main actor. The returned rule reads no file, so a caller can ask it of
/// many session values while `Capture/` cannot change.
public func rippleBlocked(in package: URL) -> @Sendable (Session) -> Bool {
    let scan = scanSegments(in: package)
    let segments = scan.withAudio.filter { !scan.notAudio.contains($0) }
    return { rippleBlocked(segments: segments, session: $0) }
}

/// The segment names of the CAFs in `Capture/`, in name order. A missing folder has none.
func captureSegments(in package: URL) throws(FinalizeError) -> [SegmentName] {
    let names = try captureNames(in: package) { FinalizeError.readFailed(file: captureFolderName, errno: $0) }
    return names.filter { $0.hasSuffix(".caf") }.compactMap(SegmentName.init(fileName:)).sorted()
}

/// The file names in `Capture/`. A missing folder has none. A folder that exists and does not list
/// throws `fault` of its errno.
func captureNames<Fault: Error>(in package: URL, fault: (Int32) -> Fault) throws(Fault) -> [String] {
    let folder = package.appending(path: captureFolderName)
    if let code = openErrno(folder.path) {
        if code == ENOENT { return [] }
        throw fault(code)
    }
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw fault(EIO) }
    return names
}

/// The bytes of the package file at `file` (package-relative). Nil when it is missing (ENOENT);
/// another errno throws `.readFailed`, a fault that can go away.
func readPackageFile(_ file: String, in package: URL) throws(FinalizeError) -> Data? {
    let url = package.appending(path: file)
    if let code = openErrno(url.path) {
        if code == ENOENT { return nil }
        throw .readFailed(file: file, errno: code)
    }
    do {
        return try Data(contentsOf: url)
    } catch {
        throw .readFailed(file: file, errno: posixCode(of: error) ?? EIO)
    }
}

/// The errno of `open(path, O_RDONLY | O_NONBLOCK)`, or nil when the item opens. A FIFO opens
/// at once, with no wait for a writer. A folder opens too.
func openErrno(_ path: String) -> Int32? {
    let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return errno }
    close(descriptor)
    return nil
}

/// The errno of an I/O fault under an AVAudioFile error on the file at `descriptor`, or nil when
/// the file is bad, not the disk. A real I/O fault reaches AVAudioFile with no errno (-40 on a block
/// read, 'wht?' on an open), and an empty CAF also gives 'wht?'. So with no errno in the error, a
/// POSIX read of every byte decides.
func ioErrno(of error: any Error, file descriptor: Int32) -> Int32? {
    if let code = posixCode(of: error) { return code }
    var bytes = [UInt8](repeating: 0, count: 1 << 20)
    var offset: off_t = 0
    while true {
        let count = pread(descriptor, &bytes, bytes.count, offset)
        if count == 0 { return nil }
        if count > 0 {
            offset += off_t(count)
        } else if errno != EINTR {
            return errno
        }
    }
}

/// The POSIX code under a Foundation or AVFoundation error, or nil when there is none.
func posixCode(of error: any Error) -> Int32? {
    var current: NSError? = error as NSError
    while let error = current {
        if error.domain == NSPOSIXErrorDomain { return Int32(error.code) }
        current = error.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return nil
}

/// `mkdir` of `Clips/` only: a package path that moved gives ENOENT and no new package folder
/// (decision 0014). A folder that exists is fine.
func createClipsFolder(in package: URL) throws(FinalizeError) {
    guard mkdir(package.appending(path: clipsFolderName).path, 0o755) == 0 || errno == EEXIST else {
        throw .writeFailed(file: clipsFolderName, status: errno)
    }
}
