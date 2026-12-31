import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline

/// File > Export (the whole mix) and File > Export Selection (the Marks) (decision 0019).
enum ExportKind {
    case session, selection
}

/// The save panel that follows the media check of an export.
enum ExportPanelKind: Hashable {
    case mix, stems, presets
}

/// A step of Export before the export runs. The running export is `Studio.exportProgress`.
enum ExportStep: Hashable {
    /// The media check of the files that the source reads, off the main actor.
    case checking
    /// The media question: the source, the faults of the files that it reads (decision 0003), and
    /// the panel that the Export answer opens.
    case asking(ExportSource, [FileID: MediaFault], ExportPanelKind)
    /// The save panel shows.
    case choosing
    /// After the save panel, until the export starts. A split export checks its targets and can show
    /// the replace sheet, and there the user can cancel.
    case starting
}

/// The tag warnings of an exported file: the names of the chapters that it leaves out, because
/// each starts at the time of another chapter or after the audio, whether it has no chapter
/// images, and whether it has no title tag. Also the name of the file and the session revision of
/// the export.
struct ChapterWarningsShown: Equatable {
    let names: [String]
    let imagesOmitted: Bool
    let titleMissing: Bool
    let file: String
    let revision: Int

    /// Nil when no chapter is left out, the images are not omitted, and the title tag is there.
    init?(_ chapters: [Marker], imagesOmitted: Bool = false, titleMissing: Bool = false, file: String, revision: Int) {
        guard !chapters.isEmpty || imagesOmitted || titleMissing else { return nil }
        (names, self.imagesOmitted, self.titleMissing) = (chapters.map(\.name), imagesOmitted, titleMissing)
        (self.file, self.revision) = (file, revision)
    }

    /// One banner for each warning, each naming the file.
    var banners: [WindowBanner] {
        (names.isEmpty ? [] : [.chaptersDropped(names, file: file)])
            + (imagesOmitted ? [.chapterImagesOmitted(file: file)] : [])
            + (titleMissing ? [.titleMissing(file: file)] : [])
    }
}

/// The count of subtitles that an exported transcript file leaves out because they have no length, the
/// name of the file, and the session revision of the export.
struct TranscriptLeftOutShown: Equatable {
    let count: Int
    let file: String
    let revision: Int
}

extension SessionWindow {
    /// A sheet of a tool or the list of unused files shows, or waits behind another sheet.
    var draftShowing: Bool {
        takeTimeDraft != nil || duckDraft != nil || syncDraft != nil || denoiseDraft != nil || repairDraft != nil
            || debleedDraft != nil || transcribe.draft != nil || unusedFiles != nil
    }

    /// A dialog of the window shows: a sheet, an export step, or the export progress. Reduce Noise,
    /// Duck Music Under Speech, Export, and Go to Take Time are off while one shows. An alert is
    /// not in it: Export is on while the alert of a failed export shows (criterion 28).
    var dialogShowing: Bool { draftShowing || exportStep != nil || studio?.exportProgress != nil }

    /// The studio when an export can start: idle, no pending take, no dialog, and no tag write.
    var exportStudio: Studio? {
        guard !dialogShowing, let studio = idleStudio, studio.pendingTake == nil, !studio.writesTags else { return nil }
        return studio
    }

    var canExport: Bool { exportStudio.flatMap { source(of: .session, in: $0) } != nil }
    var canExportSelection: Bool { exportStudio.flatMap { source(of: .selection, in: $0) } != nil }

    /// Import Audio, Export, Export Selection, Export Chapters, and Export Transcript are off when
    /// they cannot run. Their keys have Command, so the plain-key rule does not apply. During an
    /// import, the edit items whose key no text field uses are off. Auto Level and Duck Music Under
    /// Speech are also off with no clip or a busy studio, Split Stereo to Mono with no stereo clip
    /// in the selection or when Import Audio is off (a pending take too), Reduce Noise in the same
    /// cases or with no clip on a track that it takes, Restore Original Audio with no clip on a
    /// rendered file in the selection or a busy studio, and Heal Clips with no range or a busy
    /// studio, Replace and Paste to Fill Selection with no clipboard, no range on a track, or a run of
    /// the window, and Duplicate with no range on a track and no clip set, or a run of the window. The
    /// other items are never off: a field uses their keys (0018 K1).
    func isOn(_ command: TimelineCommand) -> Bool {
        switch command {
        case .export: canExport
        case .exportSelection: canExportSelection
        case .exportChapters: canExportChapters
        case .exportStems: canExportStems
        case .exportPresets: canExport
        case .exportTranscript: canExportTranscript
        case .importAudio, .importSession: canImport
        case .importTranscript: canImportTranscript
        case .insert, .cutSelectedTracks, .fade: importJob == nil
        case .replace, .fill: rangePasteRange != nil
        case .duplicate: duplicateSource != nil
        case .autoLevel, .autoLevelPerTrack:
            importJob == nil && idleStudio?.session.tracks.contains { !$0.clips.isEmpty } == true
        case .duck: !dialogShowing && isOn(.autoLevel)
        case .findSilences: canFindSilences
        case .syncClip: syncTarget != nil
        case .splitStereo:
            canImport && idleStudio.map { !timeline.selection.stereoClips(in: $0.session).isEmpty } == true
        case .reduceNoise, .repairSound, .levelOverTime:
            !dialogShowing && canImport && idleStudio.map { !denoiseClips(in: $0.session).isEmpty } == true
        case .reduceBleed:
            !dialogShowing && canImport
                && idleStudio.map { !ReduceBleedDraft.takes(timeline.selection, in: $0.session).isEmpty } == true
        case .removeLevelOverTime:
            !dialogShowing && canImport
                && idleStudio.map { !removeRideTarget(in: $0.session).clips.isEmpty } == true
        case .transcribe: canTranscribe
        case .useAsVoiceReference: canUseAsVoiceReference(on: nil)
        // Also during a take: the popover shows with its controls off.
        case .showEffects: !roleMenuTracks.isEmpty
        case .restoreOriginal:
            importJob == nil && idleStudio.map { !restoreClips(in: $0.session).isEmpty } == true
        case .heal:
            importJob == nil && idleStudio.flatMap { timeline.selection.marks?.selection(in: $0.session) } != nil
        case .waveformZoomIn: timeline.waveformRange.zoomedIn != nil
        case .waveformZoomOut: timeline.waveformRange.zoomedOut != nil
        case .waveformZoomReset: canResetWaveformRange
        case .zoomBack: timeline.canGoBack
        case .zoomForward: timeline.canGoForward
        // No text field uses their keys, so they can be off during a take. The volume items act
        // during a take (decision 0039).
        case .raiseVolume, .lowerVolume, .resetVolume: canMix
        case .removeTrack: !holdsTake
        case .addGainPoint: canEdit
        // During a take the inspector is off and the name field goes, so no field takes their keys.
        // Add Marker and Add Chapter also act while a take records (F107).
        case .addMarker, .addChapter: canEdit || studio?.canAddTakeMarker == true
        case .moveMarker, .deleteMarker: canEdit
        case .closeGaps, .rollToPlayhead, .slipLeft, .slipRight: canEdit
        default: true
        }
    }

    /// The whole mix from frame 0 to the session end on all tracks, or the Marks on the selected
    /// tracks, cut at the session end. Nil when it has no frame.
    func source(of kind: ExportKind, in studio: Studio) -> ExportSource? {
        switch kind {
        case .session:
            return ExportSource(range: .zero..<studio.session.end)
        case .selection:
            guard let selection = timeline.selection.marks?.selection(in: studio.session) else { return nil }
            return ExportSource(
                range: selection.range.clamped(to: .zero..<studio.session.end), tracks: Set(selection.tracks))
        }
    }

    /// Cmd-E and Shift-Cmd-E: the media check, then the question when a file has a fault, then
    /// the save panel. A take or a close during the check drops its result.
    func export(_ kind: ExportKind) async {
        guard let studio = exportStudio, let source = source(of: kind, in: studio) else { return }
        await checkMedia(of: source, then: .mix, in: studio)
    }

    /// The media check of `source`, then the question when a file has a fault, then the save panel
    /// of `panel`.
    func checkMedia(of source: ExportSource, then panel: ExportPanelKind, in studio: Studio) async {
        exportStep = .checking
        let faults = await studio.exportFaults(source) ?? [:]
        guard exportStep == .checking, idleStudio === studio else {
            if exportStep == .checking { exportStep = nil }
            return
        }
        if faults.isEmpty {
            choose(source, panel, studio)
        } else {
            exportStep = .asking(source, faults, panel)
        }
    }

    var isAskingExportQuestion: Bool {
        if case .asking = exportStep { return true }
        return false
    }

    /// The alert that the window shows. An export that a disk holds can end during a take, and a modal
    /// alert would cover the recording, so `exportAlert` waits for the end of the take (decision 0019).
    var alert: WindowAlert? {
        get { ownAlert ?? exportAlert.flatMap { isTakeRunning ? nil : $0 } }
        set {
            if newValue == nil, ownAlert == nil, !isTakeRunning { exportAlert = nil }
            ownAlert = newValue
        }
    }

    /// The paths of the files of the media question.
    var exportQuestionPaths: [String] {
        guard case .asking(_, let faults, _) = exportStep, let studio else { return [] }
        return paths(of: faults, in: studio.session)
    }

    /// The media question: Export opens the save panel that the question names; Cancel ends the flow.
    func answerExportQuestion(export: Bool) {
        guard case .asking(let source, _, let panel) = exportStep else { return }
        exportStep = nil
        guard export, let studio = idleStudio else { return }
        choose(source, panel, studio)
    }

    private func choose(_ source: ExportSource, _ panel: ExportPanelKind, _ studio: Studio) {
        switch panel {
        case .mix: choose(source, studio)
        case .stems: chooseStems(source, studio)
        case .presets: openPresetSheet(source, studio)
        }
    }

    /// The save panel as a sheet of the window. OK runs the export.
    func choose(_ source: ExportSource, _ studio: Studio) {
        guard let window, let app else { return }
        exportStep = .choosing
        let savePreset: @MainActor (ExportOptions, String) -> String? = { [weak self] in
            self?.savePreset($0, name: $1, undoName: .savePreset)
        }
        let session = studio.session
        let settings = ExportSettings(
            defaults: app.defaults, sessionRate: session.sampleRate,
            plan: ExportSplitPlan(session: session, source: source),
            lacksTitle: { ExportText.lacksTitleTag(session, format: $0) })
        app.chooseExport(
            window, url.deletingPathExtension().lastPathComponent, session.sampleRate, settings,
            exportNote(session, source)?.text, savePreset
        ) { [weak self] target in
            guard let self, exportStep == .choosing else { return }
            exportStep = nil
            guard let target, let studio = idleStudio else { return }
            commitDrafts()
            exportStep = .starting
            if let split = target.split {
                Task { await self.runSet(source, target.options, split, studio) }
            } else {
                Task { await self.run(source, target, studio) }
            }
        }
    }

    /// Runs the export. A fault shows its alert, and a cancel shows nothing. A finish with a file
    /// that rendered as silence shows one alert with the files and the loudness report. A clean
    /// finish shows a banner with the file and its report, a warning when the gain is over the limit,
    /// so no modal alert takes the Record key. A refused Record shows in the sheet until the end.
    func run(_ source: ExportSource, _ target: ExportTarget, _ studio: Studio) async {
        recordRefusal = nil
        clearExportBanners()
        defer { recordRefusal = nil }
        // The file has the session of the export start: an edit during the export does not match it.
        let revision = studio.sessionRevision
        let titleMissing = ExportText.lacksTitleTag(studio.session, format: target.options.format)
        // The Studio takes its export slot before its first wait, so no agent edit runs in between.
        if exportStep == .starting { exportStep = nil }
        do throws(StudioError) {
            let result = try await studio.export(source, target.options, to: target.url, replacing: target.confirmed)
            chapterWarnings = ChapterWarningsShown(
                result.droppedChapters, imagesOmitted: result.chapterImagesOmitted, titleMissing: titleMissing,
                file: target.url.lastPathComponent, revision: revision)
            if result.faults.isEmpty {
                exportReport = ExportReportShown(report: result.loudness, url: target.url, revision: revision)
            } else {
                exportAlert = .exported(paths(of: result.faults, in: studio.session), result.loudness)
            }
        } catch .export(.cancelled) {
        } catch {
            exportAlert = .error(error)
        }
    }

    /// The range of Export Chapters: the Marks when Export Selection is on, else the whole session.
    /// `marks` is true for the Marks.
    private func chaptersRange(in studio: Studio) -> (range: Range<Frames>, marks: Bool) {
        source(of: .selection, in: studio).map { ($0.range, true) } ?? (.zero..<studio.session.end, false)
    }

    /// A scan with no sort: the menu reads it on each session change.
    var canExportChapters: Bool {
        guard let studio = exportStudio else { return false }
        let range = chaptersRange(in: studio).range
        return studio.session.markers.values.contains { $0.kind == .chapter && range.contains($0.position) }
    }

    /// Option-Command-E: the save panel, then the chapter images and an atomic write of the JSON
    /// off the main actor (`Studio.exportChapters`). The file has the session of the command. A
    /// failed write, or an item at the name of a chapter image, shows the export alert. A written
    /// file shows its banner, and also the banner of `chapterWarnings` with a chapter left out, but not
    /// after a later clear of the banners.
    func exportChapters() {
        guard let studio = exportStudio, let window, let app else { return }
        let (range, marks) = chaptersRange(in: studio)
        guard !studio.session.chapters(in: range).isEmpty else { return }
        let session = studio.session
        let dropped = session.chapterList(in: range).dropped
        exportStep = .choosing
        let name = url.deletingPathExtension().lastPathComponent + ".chapters.json"
        app.chooseChaptersExport(window, name, marks ? L10n.panelChaptersMarks.text : nil) { [weak self] target in
            guard let self, exportStep == .choosing else { return }
            exportStep = nil
            guard let target else { return }
            clearExportBanners()
            let (revision, clears) = (studio.sessionRevision, exportBannerClears)
            Task {
                do throws(ExportError) {
                    try await studio.exportChapters(
                        session, in: range, to: target.url, form: .json, replacingImages: target.confirmed != nil)
                    guard exportBannerClears == clears else { return }
                    exportReport = ExportReportShown(report: nil, url: target.url, revision: revision)
                    chapterWarnings = ChapterWarningsShown(
                        dropped, file: target.url.lastPathComponent, revision: revision)
                } catch {
                    exportAlert = .error(.export(error))
                }
            }
        }
    }

    /// On when an export can start and the session has a transcript.
    var canExportTranscript: Bool { exportStudio.map { !$0.session.transcriptNames.isEmpty } == true }

    /// File > Export Transcript: the save panel, then the file of `dirigible transcript export` for
    /// the session of the Save click. An open correction is saved first, and a refused one stops the
    /// command. The write runs off the main actor (`Studio.exportTranscript`). A
    /// fault shows its alert, and a session with no word on the timeline shows it with no panel. A written
    /// file shows its banner, and also the banner of `transcriptLeftOut` with subtitles left out because
    /// they have no length, but not after a later clear of the banners.
    func exportTranscript() {
        guard let studio = exportStudio, let window, let app, !holdsRefusedCorrection() else { return }
        let transcripts = studio.session.transcriptsOnTimeline
        guard !transcripts.isEmpty else {
            exportAlert = .transcriptExport(.cues(.noCue))
            return
        }
        exportStep = .choosing
        app.chooseTranscriptExport(
            window, url.deletingPathExtension().lastPathComponent, transcripts, studio.session.transcriptTracks()
        ) { [weak self] target in
            guard let self, exportStep == .choosing else { return }
            exportStep = nil
            guard let target else { return }
            commitDrafts()
            let (session, revision) = (studio.session, studio.sessionRevision)
            clearExportBanners()
            let clears = exportBannerClears
            Task {
                do throws(TranscriptExportError) {
                    let left = try await studio.exportTranscript(
                        session, transcript: target.transcript, as: target.form, speakers: target.speakers,
                        to: target.url)
                    guard exportBannerClears == clears else { return }
                    exportReport = ExportReportShown(report: nil, url: target.url, revision: revision)
                    guard left > 0 else { return }
                    transcriptLeftOut = TranscriptLeftOutShown(
                        count: left, file: target.url.lastPathComponent, revision: revision)
                } catch {
                    exportAlert = .transcriptExport(error)
                }
            }
        }
    }

    /// The banners of the earlier export: each export start and each take start removes them.
    func clearExportBanners() {
        exportBannerClears += 1
        exportReport = nil
        chapterWarnings = nil
        exportSet = nil
        stemsShown = nil
        transcriptLeftOut = nil
    }

    /// The Cancel button of the progress sheet.
    func cancelExport() { studio?.cancelExport() }

    /// The pool path of each file, sorted.
    func paths(of faults: [FileID: MediaFault], in session: Session) -> [String] {
        faults.keys.map { session.files[$0]?.path ?? $0.rawValue }.sorted()
    }
}
