import DirigibleCore
import Foundation

/// The result of `openPackage`. The studio stores the lock for its whole life.
struct OpenedPackage: Sendable {
    let lock: PackageLock
    /// The package path in `packageIdentity` form.
    var package: URL
    var session: Session
    var takeError: StudioError?
    var segmentsWithAudio: [SegmentName]
    /// The segments whose CAF opens but is not audio (decision 0037).
    var notAudioSegments: Set<SegmentName> = []
    /// The pending take that the recovery finalized.
    var recoveredTake: Recording? = nil
    /// `TakeOutcome.lostReadings` of that recovery.
    var lostReadings: Set<TrackID> = []
    /// The pool files that are not whole (decision 0016).
    var missingMedia: [FileID: MediaFault] = [:]
    /// The backups of the package, newest first (decision 0043).
    var backups: [Backup] = []
    /// The take anchors of the package, or the read fault (decision 0061).
    var takeAnchors: TakeAnchorRead = .success([:])
}

/// The result of `completeTake`. On a thrown finalize or save, `session` is the input (it keeps
/// `<recording>`) and `error` is set.
struct TakeOutcome: Sendable {
    var session: Session
    var error: StudioError?
    var segmentsWithAudio: [SegmentName]
    /// The segments whose CAF opens but is not audio (decision 0037).
    var notAudioSegments: Set<SegmentName> = []
    /// The segments of the take that have a file and no clip, in name order: no frame of their audio
    /// is from the take playhead to the end of the range of the take.
    var segmentsWithNoClip: [SegmentName] = []
    /// The tracks where a take over a range is on the timeline and no reading holds the audio that it replaced
    /// (decision 0090). Only an Undo gives that audio back.
    var lostReadings: Set<TrackID> = []
    /// The package path that the lock holds (`packageIdentity` form). Nil when the package left
    /// its volume.
    var package: URL?
    /// Nil when the package left its volume: the check cannot read it.
    var missingMedia: [FileID: MediaFault]? = nil
    /// The session of the first write of a stop that leveled, before the level (decision 0031).
    /// Nil on every other path.
    var beforeLevel: Session? = nil
    /// The backups after the writes (decision 0043). Nil when the package left its volume.
    var backups: [Backup]? = nil
    /// The take anchors after the writes, or the read fault, which never sets `error` (decision
    /// 0061). Nil when the package left its volume.
    var takeAnchors: TakeAnchorRead? = nil
}

/// The recovery marker of decision 0004, in the package root.
func marker(in package: URL) -> URL { package.appending(path: "recovery-attempt") }

/// Opens a package off the main actor: the lock, the read, `removeTemporaryFiles`, the
/// marker rules of decision 0004, `completeTake`, and the segments with audio. The sweep comes
/// after the read, so a package of a newer version does not change (decision 0024 P4). The
/// recovery of a pending take writes its `recovery` lines to `log` (decision 0059).
/// `@concurrent` keeps it off the caller's actor also with `NonisolatedNonsendingByDefault`.
@concurrent nonisolated func openPackage(
    _ package: URL, recordings: ActiveRecordings?, log: DiagnosticLog = .disabled
) async throws(StudioError) -> OpenedPackage {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let lock: PackageLock
    let session: Session
    do {
        lock = try PackageLock(package)
        session = try Session(contentsOf: package)
        if let bytes = try? Data(contentsOf: package.appending(path: "session.xml")) { lock.noteSaved(bytes) }
        session.removeTemporaryFiles(in: package, under: lock)
    } catch .locked {
        throw .locked
    } catch {
        throw .file(error)
    }
    let marker = marker(in: package)
    let identity = packageIdentity(package)
    // The list follows `session.xml`: a stale entry goes, and a pending take keeps its entry.
    func opened(_ session: Session, _ error: StudioError? = nil) -> OpenedPackage {
        recordings?.set(identity, active: session.recording != nil)
        let scan = scanSegments(in: package)
        return OpenedPackage(
            lock: lock, package: identity, session: session, takeError: error,
            segmentsWithAudio: scan.withAudio, notAudioSegments: scan.notAudio,
            missingMedia: (try? checkMedia(session, package: package)) ?? [:], backups: Backup.all(in: package),
            takeAnchors: TakeAnchors.result(package))
    }

    guard let recording = session.recording else {
        unlink(marker.path)  // A stale marker of a recovery that ended.
        return opened(session)
    }
    // An earlier recovery died: skip finalize, so a crash in it cannot repeat on every open. A link
    // at the name, also a dangling one, is a marker too, and the open never follows it.
    var info = stat()
    if lstat(marker.path, &info) == 0 { return opened(session) }
    let descriptor = open(marker.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else {
        return opened(session, .file(.writeFailed(step: marker.lastPathComponent, errno: errno)))
    }
    close(descriptor)
    let segments = (try? captureSegments(in: package))?.count { $0.take == recording.take } ?? 0
    let span = log.begin(
        .recovery, "found", ["take": .number(Int64(recording.take)), "segments": .number(Int64(segments))])
    let outcome = await completeTake(of: session, lock: lock, recordings: recordings, previous: identity)
    if case .finalize(.segmentUnreadable(let name, _, _))? = outcome.error {
        log.note(.recovery, "unreadable", level: .error, ["segment": .text(name.stem)])
    }
    if let error = outcome.error {
        span.end("done", level: .error, ["error": .text(error.journalName)])
    } else {
        span.end("done")
    }
    return OpenedPackage(
        lock: lock, package: outcome.package ?? identity, session: outcome.session, takeError: outcome.error,
        segmentsWithAudio: outcome.segmentsWithAudio, notAudioSegments: outcome.notAudioSegments,
        recoveredTake: outcome.error == nil ? session.recording : nil, lostReadings: outcome.lostReadings,
        missingMedia: outcome.missingMedia ?? [:], backups: outcome.backups ?? Backup.all(in: package),
        takeAnchors: outcome.takeAnchors ?? TakeAnchors.result(package))
}

/// The one step that open, stop, and retry share, in the package that `lock` holds now (decision
/// 0014): finalize, delete the marker, save, update the list entry, and read the segments with
/// audio. It resolves the package path once, before the finalize. The entry of `previous`, the
/// path before a move, goes. Only a retry that the user chose passes `leavingUnreadable`. Only
/// the stop passes `level`: after the save, it levels the take clips with one delta per track
/// and saves again (decision 0031). `takeMarkers` is that of `finalizeTake`; a recovery has none.
@concurrent nonisolated func completeTake(
    of session: Session, lock: PackageLock, recordings: ActiveRecordings? = nil, previous: URL? = nil,
    leavingUnreadable: Bool = false, level: Bool = false, takeMarkers: Set<MarkerID> = []
) async -> TakeOutcome {
    completeTake(
        of: session, lock: lock, recordings: recordings, previous: previous, leavingUnreadable: leavingUnreadable,
        level: level, takeMarkers: takeMarkers
    ) { session throws(SessionFileError) in try session.write(under: lock) }
}

/// `completeTake` with the save as a parameter, so that a test sees both writes and can make one
/// fail. A failed level write keeps the take and gives no error.
nonisolated func completeTake(
    of session: Session, lock: PackageLock, recordings: ActiveRecordings? = nil, previous: URL? = nil,
    leavingUnreadable: Bool = false, level: Bool, takeMarkers: Set<MarkerID> = [],
    write: (Session) throws(SessionFileError) -> Void
) -> TakeOutcome {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let package: URL
    do {
        package = try lock.package()
    } catch {
        return TakeOutcome(session: session, error: .file(error), segmentsWithAudio: [], package: nil)
    }
    var lost: Set<TrackID> = []
    func outcome(
        _ session: Session, _ error: StudioError?, noClip: [SegmentName] = [], beforeLevel: Session? = nil
    ) -> TakeOutcome {
        let identity = packageIdentity(package)
        recordings?.set(identity, active: session.recording != nil, previous: previous)
        let scan = scanSegments(in: package)
        return TakeOutcome(
            session: session, error: error, segmentsWithAudio: scan.withAudio, notAudioSegments: scan.notAudio,
            segmentsWithNoClip: noClip, lostReadings: error == nil ? lost : [], package: identity,
            missingMedia: try? checkMedia(session, package: package), beforeLevel: beforeLevel,
            backups: Backup.all(in: package), takeAnchors: TakeAnchors.result(package))
    }
    var finalized: Session
    var replaced: Range<Frames>?
    do {
        finalized = try finalizeTake(
            of: session, in: package, leavingUnreadable: leavingUnreadable, takeMarkers: takeMarkers,
            replaced: { replaced = $0 }, lostReading: { lost.insert($0) }
        ).withoutEmptyPassages
    } catch {
        unlink(marker(in: package).path)
        return outcome(session, .finalize(error))
    }
    // A crash between this delete and the save looks like a recovery not yet tried, which is safe
    // to run again.
    unlink(marker(in: package).path)
    do {
        finalized = try writeTake(finalized, before: session, lost: &lost, write: write)
    } catch {
        return outcome(session, .file(error))
    }
    let noClip = segmentsWithNoClip(of: finalized, before: session)
    guard level else { return outcome(finalized, nil, noClip: noClip) }
    let leveled: Session
    if session.recording?.range != nil {
        leveled = levelRangeTake(of: finalized, before: session, in: package, replaced: replaced)
    } else {
        let take = takeClips(of: finalized, before: session).map(\.id)
        leveled = autoLevel(Set(take), .equallyPerTrack, of: finalized, in: package).session
    }
    guard leveled != finalized else { return outcome(finalized, nil, noClip: noClip) }
    do {
        try write(leveled)
    } catch {
        return outcome(finalized, nil, noClip: noClip, beforeLevel: finalized)
    }
    return outcome(leveled, nil, noClip: noClip, beforeLevel: finalized)
}

/// Writes the session of a take or of a placement, and returns the session that it wrote. When a new reading does not
/// read back, it writes the session with no passage that the take made or changed, and adds the tracks to `lost`
/// (decision 0090). `before` is the session before the take. Each other fault throws.
private func writeTake(
    _ finalized: Session, before: Session, lost: inout Set<TrackID>, write: (Session) throws(SessionFileError) -> Void
) throws(SessionFileError) -> Session {
    do throws(SessionFileError) {
        try write(finalized)
        return finalized
    } catch {
        let bare = finalized.withoutReadings(since: before)
        guard case .wouldNotReadBack = error, !bare.tracks.isEmpty else { throw error }
        try write(bare.session)
        lost.formUnion(bare.tracks)
        return bare.session
    }
}

/// The clips of a take (decision 0031): the clips of `finalized` whose file is not in the pool of
/// `before`. A record over gives the right part of an old clip a new ID, so a new clip ID alone
/// does not mark a take clip.
func takeClips(of finalized: Session, before: Session) -> [Clip] {
    finalized.tracks.flatMap(\.clips).filter { before.files[$0.file] == nil }
}

/// The segments of a take that have a file and no clip in `finalized`, in name order. `before` is the session
/// before the finalize.
private func segmentsWithNoClip(of finalized: Session, before: Session) -> [SegmentName] {
    let placed = Set(takeClips(of: finalized, before: before).map(\.file))
    return finalized.files.keys.filter { before.files[$0] == nil && !placed.contains($0) }
        .compactMap { SegmentName(stem: $0.rawValue) }.sorted()
}

/// The placement of decision 0021, off the main actor, in the package that `lock` holds now: the
/// disk check, the anchor read, the target, the per-segment finalize, and the save. A throw or a
/// refusal gives the input session and the error; then `session.xml` does not change and no WAV
/// of the segment is new. Tests give another `write`.
@concurrent nonisolated func completePlacement(
    _ name: SegmentName, track: TrackID?, start: Frames?, of session: Session, lock: PackageLock,
    environment: CaptureEnvironment, recordings: ActiveRecordings?, previous: URL,
    write: @Sendable (Session, PackageLock) throws(SessionFileError) -> Void = {
        session, lock throws(SessionFileError) in try session.write(under: lock)
    }
) async -> TakeOutcome {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let package: URL
    do {
        package = try lock.package()
    } catch {
        return TakeOutcome(session: session, error: .file(error), segmentsWithAudio: [], package: nil)
    }
    var lost: Set<TrackID> = []
    func outcome(_ session: Session, _ error: StudioError?) -> TakeOutcome {
        let identity = packageIdentity(package)
        if identity != previous { recordings?.set(identity, active: session.recording != nil, previous: previous) }
        let scan = scanSegments(in: package)
        return TakeOutcome(
            session: session, error: error, segmentsWithAudio: scan.withAudio, notAudioSegments: scan.notAudio,
            lostReadings: error == nil ? lost : [], package: identity,
            missingMedia: try? checkMedia(session, package: package), backups: Backup.all(in: package),
            takeAnchors: TakeAnchors.result(package))
    }
    // The disk rule of a finalize, for one segment.
    let needed = wavBytes(of: [name], in: package, sampleRate: session.sampleRate) + diskMargin
    let free = environment.freeSpace(lock)
    guard free >= needed else { return outcome(session, .placementSpace(needed: needed, free: free)) }
    var placed: Session
    do throws(FinalizeError) {
        // Only a placement that needs the anchor reads it (decision 0024).
        var anchor: Recording?
        if track == nil || start == nil {
            switch try TakeAnchor.read(take: name.take, in: package) {
            case .failure(let newer)?: return outcome(session, .segment(name, .newerAnchor(version: newer.version)))
            case .success(let recording)?: anchor = recording
            case nil: break
            }
        }
        guard let target = Target(name, track: track, start: start, anchor: anchor) else {
            return outcome(session, .segment(name, .noAlignment))
        }
        switch try placeSegment(
            name, to: target, of: session, in: package, readFault: environment.placeRead,
            lostReading: { lost.insert($0) })
        {
        case .success(let session): placed = session.withoutEmptyPassages
        case .failure(let fault): return outcome(session, .segment(name, fault))
        }
    } catch {
        return outcome(session, .finalize(error))
    }
    do {
        placed = try writeTake(placed, before: session, lost: &lost) { session throws(SessionFileError) in
            try write(session, lock)
        }
    } catch {
        return outcome(session, .file(error))
    }
    return outcome(placed, nil)
}
