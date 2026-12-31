import AppKit
import DirigibleAudio
import DirigibleCore
import Foundation
import Observation

/// The running transcription job of a window: its request, its stage, its start, and the host of
/// the firewall hint.
struct TranscribeJobShown: Equatable {
    let request: TranscribeRequest
    var stage: TranscribeProgress?
    let since: ContinuousClock.Instant
    /// The host that the firewall hint names, while the download gets no byte; else nil.
    var hint: String?

    /// The second line of the banner: "No data from huggingface.co yet. Check your firewall."
    var hintText: String? { hint.map { L10n.transcribeBannerFirewall.format($0) } }

    func row(table: (L10n) -> String = { $0.text }) -> TranscribeRow {
        TranscribeRow(names: request.tracks.map(\.name), stage: stage, since: since, hint: hintText, table: table)
    }
}

/// The banner of the running job on the session of a window.
struct TranscribeRow {
    let text: String
    let fraction: Double
    let since: ContinuousClock.Instant
    let hint: String?

    init(
        names: [String], stage: TranscribeProgress?, since: ContinuousClock.Instant, hint: String?,
        table: (L10n) -> String
    ) {
        text = Self.text(names, stage, table: table)
        fraction =
            switch stage {
            case .download(let fraction), .transcribe(let fraction, _, _, _): min(1, max(0, fraction))
            case .check, .checked, nil: 0
            }
        (self.since, self.hint) = (since, hint)
    }

    /// "Downloading the speech model... 42 %", "Transcribing Host... 42 %", or, for a job over several
    /// tracks, "Transcribing Host (2 of 4)... 42 %". `table` gives the format of a key.
    private static func text(_ names: [String], _ stage: TranscribeProgress?, table: (L10n) -> String) -> String {
        let (index, percent): (Int, Int)
        switch stage {
        case .download(let fraction):
            return String(format: table(.transcribeBannerDownload), locale: .current, Self.percent(fraction))
        case .transcribe(let fraction, _, let number, _): (index, percent) = (number - 1, Self.percent(fraction))
        case .check, .checked, nil: (index, percent) = (0, 0)
        }
        let (name, count) = (names[index], names.count)
        guard count > 1 else { return String(format: table(.transcribeBannerRunning), locale: .current, name, percent) }
        return String(format: table(.transcribeBannerTracks), locale: .current, name, index + 1, count, percent)
    }

    private static func percent(_ fraction: Double) -> Int { Int((min(1, max(0, fraction)) * 100).rounded(.down)) }
}

/// What a finished job leaves in the window until the next edit (decision 0065, UI council C-7).
enum TranscribeNotice: Equatable {
    /// A take started. Transcribe Again runs the request, the tracks that are not done.
    case stopped(TranscribeRequest, revision: Int, press: Int)
    case result(TranscribeResult, revision: Int, press: Int)
}

/// How a job ended for the tracks of its request. It has at least one line.
struct TranscribeResult: Hashable {
    /// The count of the tracks that got words, and of all the tracks.
    let done: Int
    let count: Int
    /// The names of the tracks in whose audio the engine found no words, or that lost their clips during the job.
    let noWords: [String]
    /// The names of the tracks that the job passed over, because their audio has words of another transcript.
    let skipped: [String]
    /// True when no Cancel and no fault ended the job. Else the lines have no count.
    let finished: Bool

    /// Each track got words: the lines are "Transcription finished." alone.
    var allDone: Bool { finished && done == count }

    /// Nil when there is no line. `rest` has the tracks that are not done, and no track that the session lost.
    init?(_ outcome: TranscribeOutcome, rest: TranscribeRequest) {
        let empty = Set(outcome.skipped.filter { $0.reason == .noClip }.map(\.track))
        let passed = Set(outcome.skipped.filter { $0.reason == .hasWords }.map(\.track))
        (done, count) = (rest.withWords.count, rest.trackCount)
        noWords = (rest.noWords + rest.tracks.filter { empty.contains($0.id) }).map(\.name)
        skipped = rest.tracks.filter { passed.contains($0.id) }.map(\.name)
        finished = outcome.end == nil
        if noWords.isEmpty, skipped.isEmpty, !finished || done == 0 { return nil }
    }

    /// The count of the tracks with words, then one line for each kind. A job on one track names no track.
    /// `table` gives the format of a key.
    func lines(locale: Locale = .current, table: (L10n) -> String = { $0.text }) -> [String] {
        var counted: String?
        if allDone {
            counted = table(.transcribeDone)
        } else if finished, done > 0 {
            counted = String(format: table(.transcribeDoneSome), locale: locale, done, count)
        }
        let words =
            count > 1 || noWords.isEmpty
            ? trackLine(.transcribeNoWordsTracks, noWords, locale: locale, table: table) : table(.transcribeNoWords)
        let others = trackLine(.sheetTranscribeNoteSkipped, skipped, locale: locale, table: table)
        return [counted, words, others].compactMap { $0 }
    }
}

/// The text of `key` with the list of `names`, for example "No words found on Host and Guest."; nil with no
/// name. `table` gives the format of a key.
func trackLine(_ key: L10n, _ names: [String], locale: Locale, table: (L10n) -> String) -> String? {
    names.isEmpty ? nil : String(format: table(key), names.formatted(.list(type: .and).locale(locale)))
}

extension TranscribeRequest {
    /// The count of all the tracks, done or not.
    var trackCount: Int { tracks.count + withWords.count + noWords.count }

    /// The request without each track that `has` does not know.
    func keeping(_ has: (TrackID) -> Bool) -> TranscribeRequest {
        var kept = self
        kept.tracks.removeAll { !has($0.id) }
        kept.withWords.removeAll { !has($0.id) }
        kept.noWords.removeAll { !has($0.id) }
        return kept
    }

    /// The request of the tracks that are not done after a job of this request, also those that the job
    /// passed over or could not read.
    func rest(after outcome: TranscribeOutcome) -> TranscribeRequest {
        let done = Set(outcome.done.map(\.track))
        let without = Set(outcome.done.filter { $0.id == nil }.map(\.track))
        var rest = self
        rest.tracks.removeAll { done.contains($0.id) }
        rest.withWords += tracks.filter { done.contains($0.id) && !without.contains($0.id) }
        rest.noWords += tracks.filter { without.contains($0.id) }
        rest.written = outcome.written
        return rest
    }

    /// The last line of the alert after a fault, for the request of the tracks that are not done: "Finished
    /// tracks keep their words. Not transcribed: Guest and Room". With no `kept`, it has only the names.
    func stopLine(kept: Bool, locale: Locale = .current, table: (L10n) -> String = { $0.text }) -> String {
        let names = trackLine(.alertTranscribeRest, tracks.map(\.name), locale: locale, table: table)
        return [kept ? table(.alertTranscribeKept) : nil, names].compactMap { $0 }.joined(separator: " ")
    }
}

/// The Transcribe state of a window. Its own object, so a progress tick wakes only the banner.
@Observable @MainActor final class TranscribeState {
    /// The time with no byte before the firewall hint shows. It is far under the 60 s request limit.
    static let hintDelay = Duration.seconds(10)
    var draft: TranscribeDraft?
    var job: TranscribeJobShown?
    var notice: TranscribeNotice?
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var presses = 0
    /// Tests give their own folder.
    @ObservationIgnored var modelFolder: () -> URL = { WhisperModelStore.folder() }
    /// Returns at `since` plus `hintDelay`, or at a cancel. Tests give their own wait.
    @ObservationIgnored var hintWait: @MainActor (_ since: ContinuousClock.Instant) async -> Void = { since in
        try? await Task.sleep(until: since + TranscribeState.hintDelay, clock: .continuous)
    }
    /// The chunk instants of the download of the running job.
    @ObservationIgnored var download: DownloadActivity?
    @ObservationIgnored var hintTask: Task<Void, Never>?
    /// The open panel of a model file on a window: the picked file, else nil. Tests give their own.
    @ObservationIgnored var pickModelFile: @MainActor (_ parent: NSWindow?) async -> URL? = {
        await TranscribeState.livePickModelFile(in: $0)
    }
    /// The open panel and the check of Choose Model File... in the sheet.
    @ObservationIgnored var checkTask: Task<Void, Never>?
    /// The status read of the kept file at the sheet open.
    @ObservationIgnored var keptTask: Task<Void, Never>?
    /// The open panel of Locate... and Choose Model File... of a job alert.
    @ObservationIgnored var pickTask: Task<Void, Never>?
}

/// Tools > Transcribe... (decision 0065): the sheet starts a job of the studio beside the
/// write chain. The window stays editable while it runs.
extension SessionWindow {
    /// The commands are off with a dialog, a job of the window or of an agent, an import, a pending take, a take,
    /// or no track.
    var canTranscribe: Bool {
        transcribeWindowFree && canImport
            && idleStudio.map { $0.transcriptionShown == nil && !$0.session.tracks.isEmpty } == true
    }

    /// No dialog, no Transcribe job, and no import: the window rules of a Transcribe start.
    var transcribeWindowFree: Bool { !dialogShowing && transcribe.job == nil && importJob == nil }

    /// Opens the sheet on `track`, else the first selected track, else All Tracks.
    func transcribeTrack(_ track: TrackID? = nil) {
        guard canTranscribe, let studio = idleStudio else { return }
        commitDrafts()
        transcribe.notice = nil
        let session = studio.session
        let folder = transcribe.modelFolder()
        let onDisk = Set(
            TranscribeDraft.models.filter {
                FileManager.default.fileExists(atPath: folder.appending(path: $0.fileName).path)
            })
        let defaults = app?.defaults
        let language = TranscribeLanguages.first(
            stored: defaults?.string(forKey: TranscribeDraft.languageKey),
            appLanguage: Bundle.main.preferredLocalizations.first)
        transcribe.draft = TranscribeDraft(
            tracks: TranscribeDraft.choices(in: session),
            selected: track ?? timeline.selection.headerTracks(in: session).first, onDisk: onDisk, language: language,
            kept: KeptModelFile.load(for: language, from: defaults),
            remembered: TranscribeModelMemory.entry(for: language, in: defaults))
        readKeptFile()
    }

    /// Cancel and Escape of the sheet: they stop a check of a model file.
    func cancelTranscribeSheet() {
        endModelFileWork()
        transcribe.draft = nil
    }

    /// The default button of the sheet: closes it and starts the job.
    func startTranscribe(_ draft: TranscribeDraft) {
        endModelFileWork()
        transcribe.draft = nil
        draft.remember(in: app?.defaults)
        if let request = draft.request { start(request) }
    }

    /// The Transcribe Again button of the stop banner.
    func transcribeAgain() {
        guard canTranscribe, case .stopped(let request, _, _) = transcribe.notice else { return }
        start(request)
    }

    /// The banner of the job of this window, else of the job of an agent on its session; nil with no job.
    func transcribeRow(table: (L10n) -> String = { $0.text }) -> TranscribeRow? {
        if let job = transcribe.job { return job.row(table: table) }
        return studio?.transcriptionShown.map {
            TranscribeRow(names: $0.names, stage: $0.stage, since: $0.since, hint: nil, table: table)
        }
    }

    /// Cancel of the job banner, also for the job of an agent: it ends at its next stop check, and the running
    /// track adds nothing. The task cancel also reaches a job that has not joined the studio yet.
    func cancelTranscribe() {
        studio?.cancelTranscription()
        transcribe.task?.cancel()
    }

    /// Starts the job of `request`. `Studio.transcribe` refuses a busy studio, also one that started
    /// another job while the sheet or the model file panel was open. A busy studio shows the busy alert.
    func start(_ request: TranscribeRequest) {
        guard transcribeWindowFree, case .open(let studio) = phase else { return }
        commitDrafts()
        transcribe.notice = nil
        // The download comes first, and a stalled download sends no progress: show it from the start.
        var missing = false
        if case .catalog(let model) = request.model {
            missing = !FileManager.default.fileExists(
                atPath: transcribe.modelFolder().appending(path: model.fileName).path)
        }
        transcribe.job = TranscribeJobShown(request: request, stage: missing ? .download(0) : nil, since: .now)
        let download = DownloadActivity()
        transcribe.download = download
        transcribe.task = Task { [weak self] in
            do throws(StudioError) {
                let outcome = try await studio.transcribe(
                    tracks: request.tracks.map(\.id), replace: request.replace, language: request.language,
                    model: request.model, written: request.written, download: download
                ) { [weak self] stage in
                    self?.transcribe.job?.stage = stage
                    if case .download = stage { self?.waitForHint() }
                    // A passed check is kept whatever the end of the job (C10).
                    if case .checked(let record) = stage, case .file(let url, _) = request.model {
                        self?.keepModelFile(url, record, for: request.choice)
                    }
                }
                self?.show(outcome, of: request, in: studio)
            } catch {
                self?.alert = .transcribe(error, request)
            }
            self?.transcribe.hintTask?.cancel()
            self?.transcribe.hintTask = nil
            self?.transcribe.download = nil
            self?.transcribe.job = nil
            self?.transcribe.task = nil
        }
    }

    /// The end of a job that started. A take gives the stop banner alone, and its request keeps the tracks
    /// that failed. Each other end gives one alert with its errors, and the lines of the result. The lines are a
    /// banner, but VoiceOver alone reads that each track is done while the Transcript tab shows.
    private func show(_ outcome: TranscribeOutcome, of request: TranscribeRequest, in studio: Studio) {
        // A close cancels the job too, and its window shows only the alerts of the close.
        guard case .open = phase else { return }
        let rest = request.rest(after: outcome)
        var errors = outcome.failed.map(\.error)
        var fault: StudioError?
        switch outcome.end {
        case .transcriptionYielded?: return notify(in: studio) { .stopped(rest, revision: $0, press: $1) }
        case .transcriptionCancelled?:
            let key = request.trackCount > 1 ? L10n.transcribeCanceledTracks : .transcribeCanceled
            chrome?.announce(key.text, .medium)
        default: fault = outcome.end
        }
        // A track that the user removed during the job is in no count and in no name.
        let present = rest.keeping { studio.session.track($0) != nil }
        if let fault { errors.insert(fault, at: 0) }
        let kept: Bool? = fault != nil && request.trackCount > 1 ? !present.withWords.isEmpty : nil
        // A retry needs a track, also when the session lost each one that is not done.
        if let failure = WindowAlert.transcribe(errors, present.tracks.isEmpty ? rest : present, kept: kept) {
            alert = failure
        }
        let result = TranscribeResult(outcome, rest: present)
        if let result {
            if result.allDone, showsTranscript {
                chrome?.announce(L10n.transcribeDone.text, .medium)
            } else {
                notify(in: studio) { .result(result, revision: $0, press: $1) }
            }
        }
        // One bounce for a job that ended with no Cancel and no take, while the user is in another app.
        if outcome.end != .transcriptionCancelled, result != nil || !errors.isEmpty, !attention.isActive() {
            attention.inform()
        }
    }

    /// The firewall hint (U19, U27): after `TranscribeState.hintDelay` with no chunk, the banner names the
    /// host. A chunk during the wait runs the wait again. The first chunk after the hint removes it
    /// and starts the wait again. The wait ends with the download stage.
    private func waitForHint() {
        guard transcribe.hintTask == nil, let download = transcribe.download else { return }
        let start = ContinuousClock.now
        transcribe.hintTask = Task { [weak self] in
            while let wait = self?.transcribe.hintWait, !Task.isCancelled {
                let seen = download.lastChunk
                await wait(seen ?? start)
                guard let self, !Task.isCancelled, transcribe.download === download,
                    case .download(let fraction)? = transcribe.job?.stage, fraction < 1
                else { return }
                // The armed body sits in `download` until a chunk comes, so it holds the download weakly.
                let armed = download.onNextChunk(ifNoChunkSince: seen) { [weak self, weak download] in
                    guard let download else { return }
                    Task { @MainActor [weak self] in self?.chunkAfterHint(download) }
                }
                if armed, case .catalog(let model)? = transcribe.job?.request.model {
                    transcribe.job?.hint = model.url.host()
                    return
                }
            }
        }
    }

    private func chunkAfterHint(_ download: DownloadActivity) {
        guard transcribe.download === download else { return }
        transcribe.job?.hint = nil
        transcribe.hintTask = nil
        waitForHint()
    }

    /// Shows the notice of `make` at the session revision now, with a new press number.
    private func notify(in studio: Studio, _ make: (_ revision: Int, _ press: Int) -> TranscribeNotice) {
        transcribe.presses += 1
        transcribe.notice = make(studio.sessionRevision, transcribe.presses)
    }
}
