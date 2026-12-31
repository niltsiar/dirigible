import DirigibleCore
import Foundation
import Observation

/// A mono file of a split stereo that committed during a transcription job, its source file, and
/// the span of the source that it holds (decision 0065 D4).
typealias Derivation = (source: FileID, derived: FileID, span: Range<Frames>)

/// The running transcription job of a studio: its read run, and the mono files of each split stereo
/// that committed while its present track runs, in commit order (decision 0065 D5).
struct TranscribeRun {
    let run: ReadRun
    var splits: [Derivation] = []
    /// The record of the last passed check of a model file of the user in this job.
    var passed: PassedModelFile?
    /// The last fraction that the job sent, and the number of its track.
    var sent: (number: Int, fraction: Double)?
}

/// The running transcription job for the banner of a window that did not start it (decision 0065 D5). A class,
/// so a progress value wakes only the banner, and not the menus that read whether a job runs.
@Observable @MainActor public final class TranscriptionShown {
    /// The names of the tracks at the start, in the order of the job.
    public let names: [String]
    public let since: ContinuousClock.Instant
    /// Nil until the first progress value.
    public internal(set) var stage: TranscribeProgress?

    init(names: [String], since: ContinuousClock.Instant) { (self.names, self.since) = (names, since) }
}

/// The end of a transcription job that started (decision 0065 D5). A refused start throws. Each list
/// is in the order of the job.
public struct TranscribeOutcome: Hashable, Sendable {
    /// The reports of the finished tracks. Their words are in the session.
    public let done: [TranscribeReport]
    /// The tracks that the job passed over at their turn, and a track that got other words during its run.
    public let skipped: [SkippedTrack]
    /// The tracks whose audio could not be read. The job went on after each one.
    public let failed: [FailedTrack]
    /// Why the job ended before its last track: a stop or a fault. Nil after the last track.
    public let end: StudioError?
    /// The transcripts of the job, for a job over the tracks that are left.
    public let written: JobTranscripts
}

/// A track whose audio a job could not read, and the error with the file name.
public struct FailedTrack: Hashable, Sendable {
    public let track: TrackID
    public let error: StudioError
}

/// The result of one finished track of a transcription job (decision 0065 D5).
public struct TranscribeReport: Hashable, Sendable {
    public let track: TrackID
    /// Nil when the job kept no word of the track: then the session did not change.
    public let id: TranscriptID?
    public let kept: Int
    /// The words of a file that is not in the pool.
    public let skipped: Int
    /// The words with no length, or with no frame in their span (`SpanMap`).
    public let untimed: Int
    /// The transcripts that did not load, which the new transcript removed (decision 0055).
    public let dropped: [String]
    /// The language code of the engine, for example "es".
    public let language: String
    /// The record of the check of a model file of the user; nil for a catalog model.
    public let modelFile: PassedModelFile?
}

/// The stage of a transcription job and its fraction from 0 to 1. The checks of a model file come for the
/// first track that runs, and `.checked` comes again only when the file changed.
public enum TranscribeProgress: Hashable, Sendable {
    /// The model download: the received bytes over the catalog byte count.
    case download(Double)
    /// The check of a model file of the user (decision 0065, D8).
    case check
    /// The check of the model file passed with this record, before the engine starts. A job sends
    /// it also when it ends after the check with an error or a stop.
    case checked(PassedModelFile)
    /// The engine on `track`, the track `number` (from 1) of the `count` tracks of the job. The fraction is
    /// that of the whole job, weighted by the audio length of each track at the start. It never falls, and
    /// a track that the job passed over or that failed counts as done.
    case transcribe(Double, track: TrackID, number: Int, count: Int)
}

extension Studio {
    /// Transcribes the clips of each track of `tracks` with `model`, in order, as one job (decision 0065
    /// D5), and adds the words of each track as a transcript with the track name in one undo entry with
    /// `agent`. `name` is the transcript name for a list of one. For a catalog model, it downloads the
    /// model first when the model folder does not have it; for a model file of the user, it checks the
    /// file first (D8). The job runs beside the write chain: edits go on, and the words anchor to the
    /// files, so an edit during the job keeps its place. It reads each track at its turn, and passes over
    /// a track with a reason of `transcribeSkip`, but a list of one with no clip gives a report with no
    /// words. On a track that is not in `replace`, it removes no word of a transcript that is not of
    /// `written` or of the job itself, and such a track that gets other words during its run adds nothing.
    /// While the job runs, no undo removes the words of a finished track. A refused start throws: `.busy`
    /// during a take, a pending take, a take start, a level, a duck, an import, or `settle()`, while a job
    /// runs in any studio, and while another studio records, has a pending take, or starts a take;
    /// `.unknownTrack` when no track of the list exists. A track whose audio cannot be read is in `failed`,
    /// and the next track runs. A stop or another fault after the start is the `end` of the outcome:
    /// `.transcriptionYielded` for a take start in any studio, `.transcriptionCancelled` for the banner
    /// Cancel (`cancelTranscription()`), a cancel of the caller, and `settle()`. Then the running track adds
    /// nothing, and the finished tracks keep their words. A track with no kept word changes nothing and gives
    /// no ID. It returns after the save of the finished tracks. `progress` gets the stage and the fraction on
    /// the main actor.
    public func transcribe(
        tracks: [TrackID], replace: Set<TrackID>, language: WhisperLanguage, model: WhisperModelChoice,
        name: String? = nil, agent: AgentName? = nil, written: JobTranscripts = JobTranscripts(),
        download: DownloadActivity = DownloadActivity(),
        progress: @escaping @MainActor @Sendable (TranscribeProgress) -> Void = { _ in }
    ) async throws(StudioError) -> TranscribeOutcome {
        try checkIdle()
        let others = otherStudios()
        guard session.recording == nil, transcribing == nil,
            !others.contains(where: { $0.transcribing != nil || $0.session.recording != nil || $0.isStarting })
        else { throw .busy }
        if let first = tracks.first, !tracks.contains(where: { session.track($0) != nil }) {
            throw .session(.unknownTrack(first))
        }
        // The start turn: no `await` from the refusals to the join of `readRuns`, so the `exportEnd()`
        // of each later take start sees the job.
        let (environment, lock, run) = (environment, lock, ReadRun())
        readRuns.append(run)
        transcribing = TranscribeRun(run: run)
        let shown = TranscriptionShown(names: tracks.map { session.track($0)?.name ?? $0.rawValue }, since: .now)
        transcriptionShown = shown
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: environment.transcribeReason)
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let report: @MainActor @Sendable (TranscribeProgress) -> Void = { stage in
            // A late value can come after the end of the job, also during the next one.
            if self.transcribing?.run === run { shown.stage = stage }
            progress(stage)
        }
        let hop: @Sendable (TranscribeProgress) -> Void = { stage in Task { @MainActor in report(stage) } }
        // `.check` and `.checked` arrive in order and before the job ends, so a caller keeps a passed
        // check whatever the end of the job.
        let announce: @Sendable (TranscribeProgress) async -> Void = { stage in
            await MainActor.run {
                switch stage {
                case .check where self.transcribing?.passed != nil: return
                case .checked(let record) where self.transcribing?.passed == record: return
                case .checked(let record): self.transcribing?.passed = record
                default: break
                }
                report(stage)
            }
        }
        let lengths = tracks.map { session.transcribeLength($0) }
        let total = Double(max(1, lengths.reduce(0, +)))
        // Sends `part` of the track at `index` as a fraction of the job. Each value of the engine comes in a
        // main-actor task of its own, so a smaller one, or one of an earlier track, can come late: no send.
        let send: @MainActor @Sendable (Double, Int) -> Void = { part, index in
            guard let job = self.transcribing, job.run === run else { return }
            let (number, before) = (index + 1, lengths[..<index].reduce(0, +))
            let (low, high) = (Double(before) / total, Double(before + lengths[index]) / total)
            let last: (number: Int, fraction: Double) = job.sent ?? (number: number, fraction: 0)
            let value = low + part * (high - low)
            guard number > last.number || (number == last.number && value >= last.fraction) else { return }
            let fraction = max(value, last.fraction)
            self.transcribing?.sent = (number: number, fraction: fraction)
            report(.transcribe(fraction, track: tracks[index], number: number, count: tracks.count))
        }
        func checkStop() throws(StudioError) {
            guard run.cancelled.withLock({ $0 }) else { return }
            throw run.end.withLock { $0 } == .take ? .transcriptionYielded : .transcriptionCancelled
        }
        // One track: the work, the step after it, and the wait for idle up to the edit. Nil when other words
        // came to the audio that it read.
        func transcribed(
            _ track: Track, at index: Int, with model: WhisperModelChoice, written: inout JobTranscripts
        ) async throws(StudioError) -> TranscribeReport? {
            let work = await transcribeWork(
                SpanMap(clips: track.clips, session: session), session: session, lock: lock, language: language,
                model: model, environment: environment, run: run, download: download, announce: announce,
                progress: hop, fraction: { part in Task { @MainActor in send(part, index) } })
            await environment.transcribeWorkDone()
            // The end turn. A set flag decides the exit, also after an engine error.
            while true {
                try checkStop()
                let (words, modelFile): (TranscribedWords, PassedModelFile?)
                switch work {
                case .success(let done?): (words, modelFile) = done
                // No flag and no words: the engine part saw a flag that the end turn reads above.
                case .success(nil): throw .transcriptionCancelled
                case .failure(let error): throw error
                }
                if isIdle, !settling {
                    // No `await` from the flag read to the edit, so the whole change comes before the save.
                    let derived = transcribing?.splits ?? []
                    let replaces = replace.contains(track.id)
                    if !replaces, session.hasOtherWords(in: words.words.read, derived: derived, job: written) {
                        return nil
                    }
                    let added: (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String])
                    do throws(SessionError) {
                        added = try recordEdit(agent: agent, name: .transcribe) {
                            (session: inout Session) throws(SessionError) in
                            try session.addTranscript(
                                words.words, name: (tracks.count == 1 ? name : nil) ?? track.name, derived: derived,
                                replace: replaces, job: &written)
                        }
                    } catch {
                        throw .session(error)
                    }
                    if added.id != nil { holdUndo(true) }
                    return TranscribeReport(
                        track: track.id, id: added.id, kept: added.kept, skipped: added.skipped,
                        untimed: words.untimed, dropped: added.dropped, language: words.language, modelFile: modelFile)
                }
                // A level, a duck, an import, a paste, a split, a render, a placement, or a take start of
                // this studio runs. The sleep is in a task of its own, so a cancel of the caller does not
                // make the wait spin; `serialized {}` returns with no suspension after a `blockingRun`
                // turn, so the main actor would spin.
                await Task { try? await Task.sleep(for: .milliseconds(10)) }.value
            }
        }
        // From the edit of a track to the read of the next one, the main actor runs nothing else.
        func outcome() async -> TranscribeOutcome {
            var (done, skipped, failed): ([TranscribeReport], [SkippedTrack], [FailedTrack]) = ([], [], [])
            var transcripts = written
            var end: StudioError?
            do throws(StudioError) {
                for (index, id) in tracks.enumerated() {
                    try checkStop()
                    let skip = session.transcribeSkip(id, replace: replace.contains(id), job: transcripts)
                    let runs = skip == nil || (skip == .noClip && tracks.count == 1)
                    guard runs, let track = session.track(id) else {
                        skipped.append(SkippedTrack(track: id, reason: skip ?? .gone))
                        continue
                    }
                    transcribing?.splits = []
                    // The first value comes after the download or the check of the model.
                    if transcribing?.sent != nil { send(0, index) }
                    // The next check of the same file then runs no helper, also after a track that failed.
                    var choice = model
                    if case .file(let url, _) = model, let passed = transcribing?.passed {
                        choice = .file(url, passed: passed)
                    }
                    let report: TranscribeReport?
                    do throws(StudioError) {
                        report = try await transcribed(track, at: index, with: choice, written: &transcripts)
                    } catch {
                        guard case .transcription(.audioRead) = error else { throw error }
                        failed.append(FailedTrack(track: id, error: error))
                        continue
                    }
                    guard let report else {
                        skipped.append(SkippedTrack(track: id, reason: .hasWords))
                        continue
                    }
                    done.append(report)
                }
                // A last track that is passed over sends no value, and the last one of the engine can be late.
                if !done.isEmpty, let sent = transcribing?.sent, sent.fraction < 1 { send(1, tracks.count - 1) }
            } catch {
                end = error
            }
            return TranscribeOutcome(done: done, skipped: skipped, failed: failed, end: end, written: transcripts)
        }
        // A cancel of the caller at any step sets the flags that the end turn reads.
        let result = await withTaskCancellationHandler {
            await outcome()
        } onCancel: {
            run.cancel()
        }
        leaveTranscription(run)
        // A stop before the first finished track has no save to wait for.
        if !result.done.isEmpty { await serialized {} }
        return result
    }

    /// The check of a model file of the user for the Transcribe sheet (decision 0065, D8): a read
    /// run of this studio, so a take start in any studio throws `.readYielded`, `settle()` throws
    /// `.readClosed`, and a cancel of the caller throws `.transcriptionCancelled`. Each of them
    /// ends the helper. It is no job: a job in another studio does not refuse it. It throws the
    /// refusal of `checkModelFileIdle()` before any hash.
    public func checkModelFile(_ url: URL, passed: PassedModelFile?) async throws(StudioError) -> CheckedModel {
        try await modelFileRead { environment, stopped throws(ModelFileCheckError) in
            try environment.checkModelFile(url, passed, stopped)
        }
    }

    /// The SHA-256 of a kept model file at the sheet open (C24), as a read run of
    /// `checkModelFile`: each stop ends it at the next 1 MiB chunk.
    public func hashModelFile(_ url: URL) async throws(StudioError) -> String {
        try await modelFileRead { environment, stopped throws(ModelFileCheckError) in
            try environment.hashModelFile(url, stopped)
        }
    }

    /// `body` on the job thread as a read run of this studio, with the stop check of the run. The run
    /// is not joined: `settle()` sets its stop and does not wait for it, and a result that comes
    /// after a close is dropped with `.readClosed`.
    private func modelFileRead<T: Sendable>(
        _ body:
            @escaping @Sendable (CaptureEnvironment, @escaping @Sendable () -> Bool) throws(ModelFileCheckError) -> T
    ) async throws(StudioError) -> T {
        try checkModelFileIdle()
        let (environment, run) = (environment, ReadRun(joined: false))
        readRuns.append(run)
        defer { endRead(run) }
        let stopped: @Sendable () -> Bool = { run.cancelled.withLock { $0 } }
        let result = await withTaskCancellationHandler {
            await onJobThread(qos: .userInitiated) {
                Result { () throws(ModelFileCheckError) in try body(environment, stopped) }
            }
        } onCancel: {
            run.cancel()
        }
        switch result {
        case .success(let value):
            if run.end.withLock({ $0 }) == .close { throw .readClosed }
            return value
        case .failure(let error):
            guard error == .stopped || stopped() else { throw .transcription(.modelFile(error)) }
            switch run.end.withLock({ $0 }) {
            case .take: throw .readYielded
            case .close: throw .readClosed
            case nil: throw .transcriptionCancelled
            }
        }
    }

    /// The take part of the refusals of `transcribe`: `.busy` while this studio is not idle or
    /// records, and while another studio records, has a pending take, or starts a take. No hash
    /// and no helper of a model file starts then.
    public func checkModelFileIdle() throws(StudioError) {
        try checkNotBusy()
        guard session.recording == nil,
            !otherStudios().contains(where: { $0.session.recording != nil || $0.isStarting })
        else { throw .busy }
    }

    /// The Cancel of the Transcribe banner: sets the flags of the running job, with no wait. The job
    /// ends at its next stop check with `.transcriptionCancelled`, and the running track adds nothing.
    public func cancelTranscription() { transcribing?.run.cancel() }

    /// Takes the job of `run` out of `transcribing` and `readRuns`, and lets Undo take back its entries.
    private func leaveTranscription(_ run: ReadRun) {
        holdUndo(false)
        if transcribing?.run === run { (transcribing, transcriptionShown) = (nil, nil) }
        endRead(run)
    }
}
