import DirigibleCore
import Foundation

extension Studio {
    /// Makes a package where nothing exists, then opens it: an empty session at a rate, or a copy
    /// of a template with `copyTemplate` (decision 0079). Throws `.file(.exists)` or
    /// `.template(_)`, and changes nothing, when anything is at the path.
    public static func create(
        _ package: URL, source: NewSessionSource, recordings: ActiveRecordings? = nil, peakCache: URL? = nil,
        log: DiagnosticLog = .disabled, copyJobs: CopyJobs? = nil,
        progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }
    ) async throws(StudioError) -> Studio {
        switch source {
        case .rate(let rate): try await createPackage(package, sampleRate: rate)
        case .template(let template): try await copyTemplate(template, to: package, jobs: copyJobs, progress: progress)
        }
        return try await open(package, recordings: recordings, peakCache: peakCache, log: log)
    }

    /// Derived, not stored: `session.recording` while the transport is idle (decision 0004).
    public var pendingTake: Recording? { transport == .idle ? session.recording : nil }

    /// Runs finalize again for the pending take (decision 0004). With no pending take, it does
    /// nothing. A success records one undo entry. A failure keeps the take pending and throws.
    /// With `leavingUnreadable`, a segment that throws `.segmentUnreadable` stays unplaced and
    /// the take ends without it (decision 0021). Only a choice of the user sets it. It first waits
    /// for each writer that the stop left unfinished, until `stopLimit` after the call; a writer
    /// that still does not answer throws `.writerDidNotStop` with no finalize (decision 0030).
    public func retryFinalize(leavingUnreadable: Bool = false) async throws(StudioError) {
        try checkIdle()
        guard let take = pendingTake?.take else { return }
        let deadline = ContinuousClock.now + environment.stopLimit
        transport = .finalizing(take: take)
        environment.log.note(.take, "retry-finalize", ["unfinished": .number(Int64(unfinishedWriters.count))])
        let error = await serialized { () async -> StudioError? in
            if let error = await finishUnfinished(by: deadline) {
                takeError = error
                transport = .idle
                return error
            }
            do throws(StudioError) {
                try await completeLogged(take, leavingUnreadable: leavingUnreadable)
            } catch {
                return error
            }
            return nil
        }
        if let error { throw error }
    }

    /// Starts a take on the armed tracks (decision 0013). The device lookup, the microphone
    /// access read, the disk check, and the save run off the main actor; meanwhile every other
    /// entry point throws `.busy`. A throw changes nothing. A device that does not attach after
    /// the save is lost, and the take goes on. The take attaches before a running monitor
    /// releases its devices (decision 0015). With `preRoll` (whole seconds), the Player plays the
    /// take mix from that time before the playhead, and the take starts at the heard playhead
    /// (decision 0070).
    public func startRecording(armed: [TrackID], playhead: Frames? = nil, preRoll: Int? = nil)
        async throws(StudioError)
    {
        _ = try await beginRecording(armed: armed, playhead: playhead, preRoll: preRoll)
    }

    /// `startRecording`, which also returns the take and the generation that it started. A stop
    /// can end that take before this call returns. With `timed`, each writer
    /// ends with the sound of the take start + its length (`DeviceWriter.end`), and `stop` is the
    /// host time of the timed stop (`timedTakeStop`). The end is set before the hand-over waits, so
    /// no drain writes past it. `beginRecording` writes its first and last line.
    func startSteps(armed: [TrackID], playhead: Frames?, timed: TimedTake?, preRoll: Int?) async throws(StudioError)
        -> (
            take: Int, generation: Int, stop: UInt64?
        )
    {
        try checkIdle()
        guard pendingTake == nil else { throw .busy }
        (isStarting, startCancel) = (true, nil)
        endEffectPreviewForTake()
        let stopped = endPlayForTake()
        await rawSweepsEnded()
        let queued = ContinuousClock.now
        // The whole start is one step of the chain, so a stop or a settle never sees half of it.
        let result = await serialized { () async -> Result<(take: Int, generation: Int, stop: UInt64?), StudioError> in
            defer { isStarting = false }
            environment.log.note(.take, "write-chain", ["ms": .since(queued)])
            await settleBuffers()
            let playhead = await takePlayhead(stopped, playhead)
            // Before the start: a conversion that traps after the save of <recording> would leave a
            // pending take.
            let length = timed.map { Self.saturatedNanos($0.length(from: playhead, sampleRate: session.sampleRate)) }
            let (started, free): (StartedTake, Int64)
            do throws(StudioError) {
                (started, free) = try await prepareTake(
                    of: session, lock: lock, armed: armed, playhead: playhead, range: timed?.range,
                    environment: environment, recordings: recordings, endExport: exportEnd(),
                    anchor: preRoll.map {
                        preRollStep(seconds: $0, at: playhead, until: timed?.range?.end, armed: armed)
                    })
            } catch {
                if preRoll != nil { await endFaultedPreRoll(at: playhead) }
                return .failure(error)
            }
            let deadline = ContinuousClock.now + environment.startLimit
            begin(started)
            let cut = WaitCut()
            startCut = cut
            var stop: UInt64?
            let takeStart = started.session.recording?.takeStartHostTimeNanos ?? 0
            // Before the device gives audio, so a cancelled take has none, also when this start ends after T.
            if let cancel = startCancel, cancel < takeStart {
                for writer in writers.values { writer.end(atHostNanos: cancel) }
            } else {
                startCancel = nil
            }
            if let length {
                let (sum, overflow) = takeStart.addingReportingOverflow(length)
                let end = overflow ? UInt64.max : sum
                for writer in writers.values { writer.end(atHostNanos: end) }
                stop = timedTakeStop(end: end, devices: started.routes.map(\.device))
            }
            let channels = self.armed.compactMap { session.track($0.id)?.layout.channelCount }.reduce(0, +)
            recordTimeLeft = DirigibleAudio.remainingRecordTime(
                free: free, wav: 0, channels: channels, rate: session.sampleRate)
            let assertion = environment.log.begin(.take, "sleep-assertion-begin")
            sleepAssertion = environment.makeSleepAssertion()
            assertion.end("sleep-assertion")
            diskWatcher = watchDisk(channels: channels)
            // A stop from now on waits for this step and does not throw `.busy`.
            isStarting = false
            await environment.afterStart()
            await startApps(by: deadline, cut: cut)
            await handOver(by: deadline, cut: cut)
            startCut = nil
            return .success((started.take, generation, stop))
        }
        return try result.get()
    }

    /// Stops the take: drains and closes each device writer, starts the monitor of the request
    /// again, then finalizes and saves (0004), then levels the take clips and saves again (0031).
    /// With no take, it does nothing. A success records one undo entry, and one more when the
    /// level changes a gain. A failure keeps the take pending and throws. A writer that never
    /// attached is given up, and the stop waits for each other writer until one deadline: the call
    /// plus `stopLimit`. Each finish starts at the call on its writer queue, and a writer is on time
    /// when its queue ended the finish by the deadline. When a writer misses it, no finalize runs:
    /// the take stays pending with its audio on disk, and the stop throws `.writerDidNotStop`
    /// (decision 0030).
    public func stopRecording() async throws(StudioError) {
        try await stop(.requested)
    }

    /// Releases each device of the monitor request, waits for a take start in progress, and stops a take
    /// that records. The listened tracks stay: the window owns that request. A finalize that another stop
    /// started runs on. Quit calls it for every window before the first `settle()`, which can wait for a
    /// job for ever (decision 0014).
    public func endTake() async {
        // The monitor order does not wait for a finalize in progress.
        monitorRequest = []
        await monitorTurns.run { await applyMonitor() }
        while true {
            await startsQueued()
            guard case .recording = transport else { return }
            try? await stop(.requested)
        }
    }

    /// Cancels the take whose start runs, when this call comes before T: the take ends with no audio when the start
    /// returns. After T, or with no start, it does nothing.
    public func cancelStart() {
        guard isStarting, startCancel == nil else { return }
        startCancel = environment.hostNanos()
        Task {
            await startsQueued()
            guard startCancel != nil, case .recording = transport else { return }
            try? await stop(.requested)
        }
    }

    func stop(_ end: TakeEnd) async throws(StudioError) {
        if case .finalizing = transport { throw .busy }
        guard !isStarting else { throw .busy }
        guard case .recording(let take) = transport else { return }
        environment.log.note(.take, "stop-request", ["take": .number(Int64(take)), "end": .text("\(end)")])
        let (called, mine) = (ContinuousClock.now, generation)
        let isCancelled = end == .requested && (startCancel != nil || preRollFrame != nil)
        transport = .finalizing(take: take)
        // Before the first await, so a `settle()` during the Player stop waits for the finalize.
        let ticket = writeTicket()
        // E1: the take ends now on every track, also while an app attach waits for the prompt.
        let now = hostNanosNow()
        stopLive()
        diskWatcher?.cancel()
        diskWatcher = nil
        takeTimer?.cancel()
        takeTimer = nil
        // A stop before T gives 0 s.
        let seconds = session.recording.map { Double(now - min(now, $0.takeStartHostTimeNanos)) / 1e9 }
        for writer in writers.values { writer.end(atHostNanos: now) }
        // A writer that never attached holds no audio, so the stop does not wait for it; its queued
        // finish runs after its attach returns. The start step returns at once. Its copy holds no
        // audio either, so it ends now and does not hold the copy wait.
        let abandoned = writers.values.filter { $0.abandon() }
        for writer in abandoned {
            writer.finishLater()
            writer.copy?.finish()
            environment.log.note(.take, "abandoned", ["writer": .text(writer.name)])
        }
        // The deadline counts from `called`, so no await comes before each finish is on its queue.
        for writer in writers.values where !abandoned.contains(where: { $0 === writer }) { writer.finishLater() }
        // After the take end, so the Player stop does not make the take longer. The playhead of a
        // stop before T is T (decision 0070).
        if let recording = session.recording, recording.isPreRoll { await endPreRoll(at: recording.playheadFrame) }
        startCut?.cut()
        let error = await serialized(ticket: ticket) { () async -> StudioError? in
            let deadline = called + environment.stopLimit
            let (gaps, unfinished) = await finishWriters(from: called, by: deadline, abandoned: abandoned)
            // The waits stop counting the copy of a late writer, and its writer finishes it (0082).
            for late in unfinished {
                late.writer.copy?.release()
                stopCopy(of: late, generation: mine)
            }
            let skipped = abandoned + unfinished.map(\.writer)
            let silent = await silentTracks(skipping: skipped)
            let noSignal = await noSignalTracks(skipping: skipped)
            let dropped = armed.compactMap { track in
                track.writer.droppedFrames > 0 ? (track.id, track.writer.droppedFrames) : nil
            }
            let wav = writers.values.reduce(Int64(0)) { $0 + $1.wavBytes }
            lastTake = TakeResult(
                take: take, end: end, gaps: gaps, droppedFrames: Dictionary(uniqueKeysWithValues: dropped),
                silent: silent, noSignal: noSignal,
                lateStarts: Set(armed.filter { $0.writer.startedLate }.map(\.id)), secondCopy: nil,
                isCancelled: isCancelled)
            writers = [:]
            secondCopyState = nil
            armed = []
            liveTracks = [:]
            recordingSince = nil
            recordTimeLeft = nil
            savesNothing = false
            // Before the monitor: it skips the device of each unfinished writer.
            unfinishedWriters = unfinished
            // The come back returns its monitor turn before the finalize (decision 0015).
            await monitorTurns.run { await applyMonitor() }
            defer { sleepAssertion = nil }
            if let late = unfinished.first {
                logLate(unfinished)
                takeError = .writerDidNotStop(late.writer.name)
                dropLiveTake()
                takeChain.end(at: sessionRevision)
                transport = .idle
                return takeError
            }
            do throws(StudioError) {
                try await completeLogged(take, level: true, wav: wav, seconds: seconds)
            } catch {
                return error
            }
            return nil
        }
        // After the turn, so neither the stop nor the next take waits for the copy (decision 0082).
        let deadline = called + environment.stopLimit
        secondCopyWait = Task { await waitForSecondCopy(take: take, generation: mine, by: deadline) }
        if let error { throw error }
    }

    /// Finalize, the marker, the save, and the level of a stop off the main actor, then the outcome.
    /// Call it only in a `serialized` turn, so its save does not race another package write. A cancelled take has no
    /// range reports, also after Retry Finalize.
    func complete(
        _ take: Int, leavingUnreadable: Bool = false, level: Bool = false
    ) async throws(StudioError) {
        takeChain.begin(at: sessionRevision)  // Retry Finalize has no take start.
        defer { takeChain.end(at: sessionRevision) }
        transport = .finalizing(take: take)
        await environment.beforeFinalize()
        var outcome = await completeTake(
            of: session, lock: lock, recordings: recordings, previous: url, leavingUnreadable: leavingUnreadable,
            level: level, takeMarkers: takeMarkers)
        if let lastTake, lastTake.take == take, lastTake.isCancelled { outcome.rangeReports = [] }
        takeError = outcome.error
        if outcome.error == nil { takeEnded(outcome.session) } else { dropLiveTake() }
        try apply(outcome, name: .record)
        sweepRaw()
    }

    /// Places an unplaced segment (decision 0021): on the track of its arm at its recorded time
    /// (the take anchor), or on `track` and at `start` when given. A negative `start` throws
    /// `.segment(segment, .session(.frameOutOfRange))`. A running play stops first, as
    /// at a take start. The conversion and the save run off the main actor; meanwhile every other
    /// entry point throws `.busy`. A success records one undo entry and returns the clip ID, or
    /// nil when the segment has no frame from the take playhead to the end of the range of the take:
    /// then it is a pool file with no clip. A throw changes nothing.
    public func place(_ segment: SegmentName, on track: TrackID? = nil, at start: Frames? = nil)
        async throws(StudioError) -> ClipID?
    {
        try checkIdle()
        guard unplacedSegments.contains(segment) else { throw .segment(segment, .notUnplaced) }
        // The per-segment finalize moves an aligned start before the floor into the offset; a
        // given start is a timeline position, so it cannot be negative.
        if let start, start < .zero { throw .segment(segment, .session(.frameOutOfRange)) }
        let stopped = endPlayForTake()
        transport = .placing(segment)
        let error = await serialized { () async -> StudioError? in
            _ = await takePlayhead(stopped, nil)  // The Player stops.
            await environment.beforeFinalize()
            let outcome = await completePlacement(
                segment, track: track, start: start, of: session, lock: lock, environment: environment,
                recordings: recordings, previous: url)
            do throws(StudioError) { try apply(outcome, name: .place) } catch { return error }
            sweepRaw()
            return nil
        }
        if let error { throw error }
        return session.clip(ClipID(segment.stem)).map { _ in ClipID(segment.stem) }
    }

    /// The device writer of `uid` in the take that records. For tests.
    func writer(_ uid: String) -> DeviceWriter? { writers[uid] }

    /// The IDs of the clips of take `take` on every track, in segment name order.
    public func clipIDs(ofTake take: Int) -> [ClipID] {
        session.tracks.flatMap(\.clips).compactMap { clip in SegmentName(id: clip.id.rawValue).map { ($0, clip.id) } }
            .filter { $0.0.take == take }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.1)
    }
}

/// `Session.create` off the main actor.
@concurrent nonisolated func createPackage(_ package: URL, sampleRate: Int) async throws(StudioError) {
    dispatchPrecondition(condition: .notOnQueue(.main))
    do { try Session.create(at: package, sampleRate: sampleRate) } catch { throw .file(error) }
}

/// The autosave step, off the main actor. Returns the package path that it wrote, in
/// `packageIdentity` form, and the backups after the write (decision 0043), or the error of the
/// write. A write into a package that moved from `previous` moves its list entry.
@concurrent nonisolated func writeSession(
    _ session: Session, lock: PackageLock, previous: URL, recordings: ActiveRecordings?,
    _ save: @Sendable (Session, PackageLock) async throws(SessionFileError) -> URL
) async -> Result<(package: URL, backups: [Backup]), StudioError> {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let written: URL
    do throws(SessionFileError) {
        written = try await save(session, lock)
    } catch {
        return .failure(.file(error))
    }
    let package = packageIdentity(written)
    if package != previous { recordings?.set(package, active: session.recording != nil, previous: previous) }
    return .success((package, Backup.all(in: written)))
}
