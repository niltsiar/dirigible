import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline

/// The running import of a window (decision 0040). The banner row shows it with the file name of
/// `Studio.importRun`.
struct ImportJob {
    /// Tells this job from the next one: the banner task of a job guards on it.
    let id = UUID()
    var progress = 0.0
    /// The index of the file of a chain that `progress` is for. A paste is file 0.
    var file = 0
    var task: Task<Void, Never>?
    /// False until the banner shows: the blocking jobs that `startDelayedBanner` starts show it only
    /// after `bannerWait`, so a clone or a short job shows none (`ui-panel.md` item 1). A file
    /// import shows it at once.
    var visible = true
}

/// The target of File > Import Audio (decision 0040): the playhead on the one track that the
/// headers show as selected, else a new track. A clip set selects no track (decision 0038).
func importTarget(_ selection: Selection, in session: Session, playhead: Frames) -> ImportTarget {
    let tracks = selection.headerTracks(in: session)
    return ImportTarget(track: tracks.count == 1 ? tracks[0] : nil, start: playhead)
}

extension StudioError {
    /// A refusal of one file that does not stop a chain of imports (run 13c): the other files
    /// can still import. The switch names each import error, so a new case needs a choice.
    var skipsFile: Bool {
        guard case .audioImport(let error) = self else { return false }
        switch error {
        case .notAudio, .tooManyChannels, .notDownloaded: return true
        case .unreadable, .space, .cancelled, .write, .session: return false
        }
    }
}

extension SessionWindow {
    /// Starts a blocking window job with no banner until `bannerWait` ends. The caller sets
    /// `importJob?.task`. If this job still runs after the wait, the banner shows and VoiceOver
    /// reads `announcement`, when there is one. A job that ended, or a later job, gets nothing.
    func startDelayedBanner(announcing announcement: String?) {
        // A blocking run: a typed name that waits for it is lost (run 13c, plan gate 2 item 1).
        commitDrafts()
        let job = ImportJob(visible: false)
        importJob = job
        let wait = bannerWait
        Task { [weak self] in
            await wait()
            guard let self, importJob?.id == job.id else { return }
            importJob?.visible = true
            if let announcement { chrome?.announce(announcement, .high) }
        }
    }

    /// File > Import Audio… is on: the studio is idle, no take waits, and no import runs.
    var canImport: Bool { importJob == nil && idleStudio.map { $0.pendingTake == nil } == true }

    /// File > Import Audio…: the open panel as a sheet of the window, then the import.
    func chooseImport() {
        guard canImport, let window, let app else { return }
        app.chooseImport(window) { [weak self] url in
            guard let self, let url, let studio = idleStudio else { return }
            startImport([url], to: importTarget(timeline.selection, in: studio.session, playhead: studio.playhead))
        }
    }

    /// Imports `urls` one after the other at `target`, with one undo entry each (run 13c). It first
    /// saves the typed names and inspector value. The banner shows the name of each file, the
    /// progress, and Cancel. The chain skips a file that is not audio, has more than 2 channels,
    /// or is not downloaded; a cancel or another error stops it. At the end, the new clips are
    /// selected, and one alert gives the error of each file that did not import and the names of
    /// the files after a stop. A cancel shows the alert only for skipped files.
    func startImport(_ urls: [URL], to target: ImportTarget) {
        commitDrafts()
        guard canImport, let studio = idleStudio else { return }
        importJob = ImportJob()
        importJob?.task = Task { [weak self] in
            var (clips, errors, notImported) = ([ClipID](), [StudioError](), [String]())
            chain: for (n, url) in urls.enumerated() {
                self?.importJob?.progress = 0
                self?.importJob?.file = n
                self?.chrome?.announce(L10n.importBanner.format(url.lastPathComponent), .high)
                do throws(StudioError) {
                    clips.append(
                        try await studio.importAudio(url, to: target) { [weak self] in
                            self?.importProgressed($0, file: n)
                        })
                } catch .audioImport(.cancelled) {
                    break chain
                } catch {
                    errors.append(error)
                    guard error.skipsFile else {
                        notImported = urls[(n + 1)...].map(\.lastPathComponent)
                        break chain
                    }
                }
            }
            if let set = ClipSet(Set(clips)) { self?.timeline.selection = .clips(set) }
            if !errors.isEmpty {
                self?.alert = urls.count == 1 ? .error(errors[0]) : .importChain(errors, notImported: notImported)
            }
            self?.importJob = nil
        }
    }

    /// A progress hop of file `file` of the running import. Hops can arrive out of order, so the
    /// bar keeps the largest fraction. A hop of another file changes nothing.
    func importProgressed(_ fraction: Double, file: Int = 0) {
        if let job = importJob, job.file == file { importJob?.progress = max(job.progress, fraction) }
    }

    /// The Cancel button of the banner. The import ends within one block. An import that the
    /// window did not start, an agent import, ends through the studio (decision 0049).
    func cancelImport() {
        if let task = importJob?.task { task.cancel() } else { studio?.cancelImport() }
    }

    /// The fraction of the import bar: the job of the window first, which a chain resets for each
    /// file and a paste or an image fills, else the import of an agent in the studio.
    var importBarProgress: Double { importJob?.progress ?? studio?.importProgress ?? 0 }
}

/// Why a file gave no transcript: the system could not read it (`reason` is its text), or its
/// content is no transcript.
enum TranscriptReadError: Error, Sendable {
    case unreadable(reason: String)
    case notTranscript
    case notUTF8
}

extension SessionWindow {
    /// File > Import Transcript… is on like Import Audio, and the session has a track for the words.
    var canImportTranscript: Bool { canImport && idleStudio?.session.tracks.isEmpty == false }

    /// File > Import Transcript…: the open panel as a sheet of the window, with a Track pop-up that
    /// starts at the first selected track, else the first track.
    func chooseTranscriptImport() {
        guard canImportTranscript, let window, let studio = idleStudio else { return }
        let tracks = studio.session.tracks.map { (id: $0.id, name: $0.name) }
        let first = timeline.selection.headerTracks(in: studio.session).first ?? tracks[0].id
        ExportPanel.beginTranscriptImport(for: window, tracks: tracks, selected: first) { [weak self] target in
            guard let target else { return }
            self?.importTranscript(from: target.url, track: target.track)
        }
    }

    /// Imports the transcript file at `url` through the clips of `track`, with the times from
    /// timeline frame 0 (decision 0055). The read and the parse run off the main actor. From the
    /// panel answer to the edit, the import is a job, so the item and the pane button are off. The
    /// import is one edit, so it is one undo step; a file that does not parse changes nothing.
    func importTranscript(from url: URL, track: TrackID) {
        commitDrafts()
        guard canImportTranscript else { return }
        importJob = ImportJob(visible: false)
        let read = Task.detached { () -> Result<TranscriptFile, TranscriptReadError> in
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                let reason = (error as NSError).localizedFailureReason ?? error.localizedDescription
                return .failure(.unreadable(reason: reason))
            }
            do throws(TranscriptFileError) {
                return .success(try TranscriptFile(data: data))
            } catch {
                return .failure(error == .notUTF8 ? .notUTF8 : .notTranscript)
            }
        }
        importJob?.task = Task { [weak self] in
            let result = await read.value
            self?.finishTranscriptImport(result, from: url, track: track)
            self?.importJob = nil
        }
    }

    private func finishTranscriptImport(
        _ result: Result<TranscriptFile, TranscriptReadError>, from url: URL, track: TrackID
    ) {
        let file: TranscriptFile
        switch result {
        case .success(let parsed): file = parsed
        case .failure(.unreadable(let reason)):
            alert = .transcriptImport(L10n.alertTranscriptUnreadable.format(url.lastPathComponent, reason))
            return
        case .failure(.notTranscript):
            alert = .transcriptImport(L10n.alertTranscriptBadFile.format(url.lastPathComponent))
            return
        case .failure(.notUTF8):
            alert = .transcriptImport(L10n.alertTranscriptEncoding.format(url.lastPathComponent))
            return
        }
        guard case .open(let studio) = phase else { return }
        let takeRuns =
            switch studio.transport {
            case .recording, .finalizing: true
            default: false
            }
        guard !takeRuns, studio.pendingTake == nil else {
            alert = .transcriptImport(L10n.alertTranscriptTake.text)
            return
        }
        guard studio.isIdle else {
            alert = .transcriptImport(L10n.alertTranscriptBusy.text)
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        let report = edit(ripple: false, name: .importTranscript) { s throws(SessionError) in
            try s.importTranscript(file, name: name, track: track, at: .zero)
        }
        guard let report else { return }
        let lines = L10n.transcriptImportResult(
            skipped: report.skipped, untimed: report.untimed, repeated: report.repeated, dropped: report.dropped,
            speakers: file.speakers)
        // With nothing to report and the words in view, only VoiceOver needs the end.
        if lines == nil, showsTranscript {
            chrome?.announce(L10n.transcriptImported.text, .medium)
            return
        }
        transcriptFollow.importPresses += 1
        transcriptFollow.importReport = TranscriptImportShown(
            text: lines?.text ?? L10n.transcriptImported.text, detail: lines?.detail, leftOut: lines?.leftOut == true,
            revision: studio.sessionRevision, press: transcriptFollow.importPresses)
    }
}
