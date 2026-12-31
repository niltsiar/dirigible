import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import SwiftUI

/// The timeline side of the session window (decision 0017).
extension SessionWindow {
    /// The record-over warning (decisions 0016, 0017): Record can start, and it can reach a clip on
    /// an armed track that is not in view.
    var showsRecordOver: RecordOverWarning {
        guard canRecord, let studio else { return RecordOverWarning() }
        return recordOverHidden(
            session: studio.session, armed: armed, playhead: studio.playhead, visible: timeline.visible)
    }
}

extension SessionWindow {
    /// An item of the record-over chip. Each item first saves the typed drafts, as a ruler press
    /// does. Show Clip shows the clip with the first start in the warning, and its lane.
    func recordOver(_ action: RecordOverAction) {
        commitDrafts()
        switch action {
        case .goToEnd: transport(.seek(.end))
        case .turnOffRecord(let track): armed.remove(track)
        case .showClip:
            guard let studio else { return }
            let tracks = studio.session.tracks
            let reached = shown.recordOver.reached.compactMap { reached -> (lane: Int, start: Frames)? in
                guard let lane = tracks.firstIndex(where: { $0.id == reached.track }),
                    let clip = tracks[lane].clips.first(where: { $0.id == reached.clip })
                else { return nil }
                return (lane, clip.start)
            }
            guard let first = reached.min(by: { $0.start < $1.start }) else { return }
            timelineView?.reveal(frame: max(studio.playhead, first.start), lane: first.lane)
        }
    }

    /// The effects of a timeline gesture (decision 0020). A commit makes one undo entry when the
    /// session is still the session of the mouse-down. Else, or during a take, it changes nothing
    /// and shows no alert. Studio refuses a ripple trim under a pending or split take, with a beep.
    func apply(_ effects: [GestureEffect]) {
        guard let studio else { return }
        for effect in effects {
            switch effect {
            case .selection(let selection): timeline.selection = selection
            case .seek(let frame):
                resumeTranscriptFollow()
                Task { await studio.perform(.seek(.frame(frame))) }
            case .currentMarker(let id): timeline.marker = id
            case .beep: beep()
            case .stopAnnouncement: postAnnouncement(L10n.timelineReadoutStopped.text, priority: .high)
            case .commit(let commit):
                let applied = edit(ripple: commit.ripple, name: commit.name) { session in commit.apply(to: &session) }
                guard applied == true else { continue }
                if let selection = commit.selection { timeline.selection = selection }
                if let marker = commit.marker { timeline.marker = marker }
            }
        }
    }
}

/// A timeline command of the View and Edit menus (decisions 0017, 0018). Esc is
/// `cancelOperation(_:)` and reaches `UndoRoutingWindow`.
enum TimelineCommand: Hashable, CaseIterable {
    case zoomIn, zoomOut, zoomToSession, zoomToSelection, zoomBack, zoomForward, pagePrevious, pageNext, toggleFollow
    case tallerTracks, shorterTracks, fitTracks
    case waveformZoomIn, waveformZoomOut, waveformZoomReset
    case setIn, setOut, deselectAll, selectAll
    case cut, copy, paste, delete
    /// The ripple items of decision 0037: Delete and Close Gap, Insert, and the two twins that
    /// ripple only the selected tracks. Cut closes the gap too.
    case deleteCloseGap, insert, cutSelectedTracks, deleteCloseGapSelectedTracks
    /// Replace and Paste to Fill Selection (decision 0053): a paste into the selected range.
    case replace, fill
    /// Edit > Duplicate (decision 0053): a copy of the selection after it, over what is there.
    case duplicate
    case split, nudgeLeft, nudgeRight, fade, heal
    /// The trim edits of decision 0036: Close Gaps, Roll Edit to Playhead, and the two slips.
    case closeGaps, rollToPlayhead, slipLeft, slipRight
    case addMarker, addChapter, markerInfo, moveMarker, deleteMarker, previousMarker, nextMarker
    case renameTrack, removeTrack, muteTracks, soloTracks, showInFinder, importAudio, importTranscript, importSession,
        export,
        exportSelection
    case raiseVolume, lowerVolume, resetVolume
    case exportChapters, exportStems, exportPresets, exportTranscript, episodeInfo
    case autoLevel, autoLevelPerTrack, levelOverTime, removeLevelOverTime, duck, splitStereo, reduceNoise, repairSound
    /// Tools > Reduce Bleed... and the same item of the clip menu (decision 0087 D8).
    case reduceBleed
    case restoreOriginal, transcribe
    /// Track > Match Voice > Use as Voice Reference and the same item of the clip menu (decision 0074).
    case useAsVoiceReference
    /// Track > Effects... (decision 0083 D7): the effects popover of the first selected track.
    case showEffects
    case findSilences
    /// Tools > Sync Clip to Track... and the same item of the clip menu (decision 0076).
    case syncClip
    case addGainPoint, previousGainPoint, nextGainPoint
    /// Edit > Duck Selection (Shift-D): the range gain of decision 0060 at the duck depth.
    case duckSelection

    /// The selector of an item of the replaced Edit group. The item sends it from the first
    /// responder of the key window, so a focused text field takes it before the window (probe E3).
    var selector: Selector? {
        switch self {
        case .cut: #selector(NSText.cut(_:))
        case .copy: #selector(NSText.copy(_:))
        case .paste: #selector(NSText.paste(_:))
        case .delete: #selector(NSText.delete(_:))
        case .selectAll: #selector(NSResponder.selectAll(_:))
        default: nil
        }
    }

    /// True when a focused text field uses the key of the item (probes E4b, K1): the item gives
    /// the key-down to the field first. Cut, Copy, Paste, and Select All need no forward, because
    /// their selector reaches the field (probe E3).
    var forwardsKey: Bool {
        switch self {
        case .zoomToSelection, .setIn, .setOut, .delete, .split, .nudgeLeft, .nudgeRight: true
        // Shift-Backspace and Option-Shift-Backspace delete text in a field (0018 K3).
        case .deleteCloseGap, .deleteCloseGapSelectedTracks: true
        // A text field does nothing with Command-I or Option-Command-X (probe K5 of run 12).
        case .insert, .cutSelectedTracks: false
        // A text field moves the caret to its start or end with Command-Up and Command-Down.
        case .tallerTracks, .shorterTracks: true
        case .fitTracks: false
        // A text field does nothing with Option-Command-Up, Option-Command-Down, or Option-Command-0 (U18).
        case .waveformZoomIn, .waveformZoomOut, .waveformZoomReset: false
        // A name field gets the key first: Shift-Command-V is a plain-paste habit in text fields (UQ5).
        case .replace, .fill, .duplicate: true
        case .addMarker, .addChapter, .markerInfo, .moveMarker, .deleteMarker, .previousMarker, .nextMarker: true
        // A focused text field ends its edit with Return.
        case .renameTrack, .removeTrack, .showInFinder: true
        // A focused text field types the capital letter of Shift-M, Shift-S, and Shift-D.
        case .muteTracks, .soloTracks, .duckSelection: true
        // A text field does nothing with Control-=, Control-minus, or Control-0.
        case .raiseVolume, .lowerVolume, .resetVolume: false
        case .zoomIn, .zoomOut, .zoomToSession, .zoomBack, .zoomForward, .pagePrevious, .pageNext, .toggleFollow: false
        case .deselectAll, .selectAll, .cut, .copy, .paste: false
        // A text field does nothing with Command-T (run 13a, C9).
        case .importAudio, .export, .exportSelection, .exportChapters, .episodeInfo: false
        // Export Stems, Export with Presets, Export Transcript, Import Transcript, and Import Session have no key.
        case .exportStems, .exportPresets, .exportTranscript, .importTranscript, .importSession: false
        case .autoLevel, .autoLevelPerTrack: false
        // A text field does nothing with Shift-Command-L. Remove Level Over Time has no key.
        case .levelOverTime, .removeLevelOverTime: false
        // Duck Music Under Speech... has no key (plan gate 1 item 3).
        case .duck: false
        // Find Silences has no key: a rare command, as Duck Music Under Speech.
        case .findSilences: false
        // A text field does nothing with Option-Command-G (decision 0076).
        case .syncClip: false
        // A text field does nothing with Shift-Command-D, so the key splits the stereo clips of the
        // selection with the focus in a track name field, as Insert does with Command-I.
        case .splitStereo: false
        // Reduce Noise has no key: a rare, slow command.
        case .reduceNoise: false
        // Repair Sound has no key: a rare, slow command, as Reduce Noise.
        case .repairSound: false
        // Reduce Bleed has no key: a rare, slow command, as Repair Sound.
        case .reduceBleed: false
        // A text field does nothing with Shift-Command-O.
        case .restoreOriginal: false
        // Transcribe has no key: a rare, slow command.
        case .transcribe: false
        // Use as Voice Reference has no key: a rare command.
        case .useAsVoiceReference: false
        // Effects... has Option-Command-B, which no text field uses.
        case .showEffects: false
        // A text field types a symbol with Option-K, Option-;, and Option-'.
        case .addGainPoint, .previousGainPoint, .nextGainPoint: true
        // Probe K1: a focused track name field ignores Command-F, so Fade acts on the selection.
        case .fade: false
        // Heal Clips has no key: Command-H is Hide in macOS.
        case .heal: false
        // Close Gaps has no key. A text field types the capital X of Shift-X and extends its selection
        // with Shift-Option-Left and Shift-Option-Right.
        case .rollToPlayhead, .slipLeft, .slipRight: true
        case .closeGaps: false
        }
    }

    /// The volume keys stay the typed characters. With the automatic localization, AppKit moved "="
    /// of Raise Track Volume to the "*" key of the Spanish layout, where "=" is Shift-0 (S6 check).
    /// The gain point keys also stay the typed characters: on the Spanish layout, ";" and "'" sit on
    /// other keys than on the US layout.
    var keyLocalization: KeyboardShortcut.Localization {
        switch self {
        case .raiseVolume, .lowerVolume, .resetVolume, .addGainPoint, .previousGainPoint, .nextGainPoint: .custom
        default: .automatic
        }
    }
}

extension SessionWindow {
    /// The toolbar entry (decision 0023): each command goes to the place that its menu item
    /// reaches. The Transport menu and a timeline command with no `savesNames` commit only the typed
    /// values of the Inspector and the EQ Details; Remove Track drops the name drafts of its tracks. An
    /// import and a paste from another package commit the names too, before their blocking run
    /// (`commitDrafts`).
    func run(_ command: WindowCommand) {
        // The menu items of the window actions call this function too.
        func leaf() { leafCalls?.append("\(command)") }
        // One case for each command and no `default`: a command with no case fails the build.
        switch command {
        case .timeline(let command): run(command)
        case .transport(let command): transport(command)
        case .addTrack:
            leaf()
            commitValues()
            addTrack()
        case .record:
            leaf()
            Task { await record() }
        case .recordPreRoll:
            leaf()
            Task { await recordPreRoll() }
        case .stop:
            leaf()
            Task { await stopOrPause() }
        case .toggleMonitor:
            leaf()
            monitoring.toggle()
        case .toggleInspector:
            leaf()
            toggleInspector()
        case .toggleIndex:
            leaf()
            toggleIndex()
        case .toggleSidebar:
            leaf()
            toggleSidebar()
        case .toggleSnap:
            leaf()
            app?.toggleSnap()
        case .toggleGrid:
            leaf()
            app?.toggleGrid()
        }
    }

    /// A transport command: the Transport menu and the toolbar come here (decision 0016).
    func transport(_ command: TransportCommand) {
        leafCalls?.append("\(command)")
        // A play reads the clips in time, so an archived window unarchives first (decision 0072).
        let seeks = if case .seek = command { true } else { false }
        if !seeks, startsOrSeeks(command), idleStudio?.isArchived == true {
            return unarchiveFirst { [weak self] in self?.transport(command) }
        }
        commitValues()
        if startsOrSeeks(command) { resumeTranscriptFollow() }
        transportWork = Task { await studio?.perform(command) }
    }

    /// Returns when the work of the last transport or speed key ends. The playhead of a seek
    /// that stops a play is final only then.
    func settleTransport() async { await transportWork?.value }

    /// A vari-speed change from a key, the menu, or the pop-up (decision 0052). The app owns the
    /// last speed: the window resolves the change to one speed and stores it with no await before
    /// the Studio takes it, so two changes that overlap keep the last pick.
    func speed(_ change: SpeedChange) {
        leafCalls?.append("\(change)")
        commitValues()
        guard let studio else { return }
        transportWork = Task {
            let target = change.target(from: studio.speed, last: app?.lastSpeed ?? .x150)
            if target != .one, studio.takesSpeedChange { app?.lastSpeed = target }
            await studio.changeSpeed(to: target)
        }
    }

    /// Stop and Command-period: a take stops and finalizes, else the play stops and keeps the
    /// playhead (decision 0023).
    func stopOrPause() async {
        if canStop { await stop() } else { await studio?.perform(.pause) }
    }

    /// View > Snap, the app preference: the one predicate of the gesture context and the toolbar.
    var snaps: Bool { app?.snaps == true }
    /// View > Grid, the app preference: the grid lines of the lanes and the grid target of a drag.
    var showsGrid: Bool { app?.showsGrid == true }
    var dragMode: DragMode { app?.dragMode ?? .overwrite }

    /// Runs a timeline command on this window.
    func run(_ command: TimelineCommand) {
        leafCalls?.append("\(command)")
        guard let studio else { return }
        if command.unarchivesFirst, studio.isArchived {
            return unarchiveFirst { [weak self] in self?.run(command) }
        }
        if command.savesNames { commitDrafts() } else { commitValues() }
        switch command {
        case .zoomIn: timelineView?.navigate(.zoom(by: 0.5))
        case .zoomOut: timelineView?.navigate(.zoom(by: 2))
        case .zoomToSession: timelineView?.navigate(.fitSession)
        case .zoomToSelection:
            timelineView?.navigate(.toggleSelection(timeline.selection.span(in: studio.session)))
        case .zoomBack: timelineView?.navigate(.back)
        case .zoomForward: timelineView?.navigate(.forward)
        case .pagePrevious: timelineView?.navigate(.page(.backward))
        case .pageNext: timelineView?.navigate(.page(.forward))
        case .tallerTracks, .shorterTracks, .fitTracks:
            // A lane gesture keeps the lane rows of its preview until the mouse-up (0025).
            guard timelineView?.gesture.isActive != true else { return }
            let shown = timelineView?.lanes.inputs?.laneHeight ?? 100
            switch command {
            case .tallerTracks: timeline.laneHeight = timeline.laneHeight.taller(than: shown)
            case .shorterTracks: timeline.laneHeight = timeline.laneHeight.shorter(than: shown)
            default: timeline.laneHeight = .automatic
            }
        case .waveformZoomIn, .waveformZoomOut, .waveformZoomReset: zoomWaveform(command)
        case .toggleFollow:
            timeline.follows.toggle()
            timeline.followHeld = false
            if timeline.follows { timelineView?.showPlayhead() }
        case .setIn: timeline.selection = .range(timeline.selection.settingIn(studio.playhead, in: studio.session))
        case .setOut: timeline.selection = .range(timeline.selection.settingOut(studio.playhead, in: studio.session))
        case .deselectAll:
            timeline.selection = .none
            timeline.marker = nil
        case .selectAll: timeline.selection = .range(Marks.all(in: studio.session))
        case .copy, .paste, .delete: runClipboard(command, studio)
        case .replace, .fill: runRangePaste(command, studio)
        case .duplicate: runDuplicate()
        case .cut, .deleteCloseGap, .insert, .cutSelectedTracks, .deleteCloseGapSelectedTracks:
            runRipple(command, studio)
        case .split, .nudgeLeft, .nudgeRight: runSplitOrNudge(command, studio)
        case .fade: runFade(studio)
        case .heal: runHeal(studio)
        case .duckSelection: runDuckSelection(studio)
        case .closeGaps, .rollToPlayhead, .slipLeft, .slipRight: runTrim(command, studio)
        case .addMarker, .addChapter, .markerInfo, .moveMarker, .deleteMarker, .previousMarker, .nextMarker:
            runMarker(command, studio)
        case .renameTrack:
            // The item stays on in a take: a disabled item takes Return from the find field (0016, K1).
            if holdsTake { return }
            // The first track that the headers show as selected; a clip set picks no track.
            guard let track = timeline.selection.headerTracks(in: studio.session).first else { return beep() }
            startRename(track)
        case .removeTrack:
            // A clip set picks clips, not tracks: Remove Track does nothing (decision 0038).
            removeTracks(timeline.selection.headerTracks(in: studio.session))
        case .muteTracks: toggleFlag(.muted)
        case .soloTracks: toggleFlag(.soloed)
        case .raiseVolume, .lowerVolume, .resetVolume: changeVolume(command, studio)
        case .showEffects:
            // As Rename Track: the first track that the headers show as selected.
            guard let track = timeline.selection.headerTracks(in: studio.session).first else { return beep() }
            showEffects(track)
        case .showInFinder: Task { await showClipsInFinder() }
        case .importAudio: chooseImport()
        case .importTranscript: chooseTranscriptImport()
        case .importSession: chooseSessionImport()
        case .export: Task { await export(.session) }
        case .exportSelection: Task { await export(.selection) }
        case .exportChapters: exportChapters()
        case .exportStems: Task { await exportStems() }
        case .exportPresets: Task { await exportWithPresets() }
        case .exportTranscript: exportTranscript()
        case .episodeInfo: showEpisodeInfo()
        case .addGainPoint, .previousGainPoint, .nextGainPoint: runGainPoint(command, studio)
        case .autoLevel: Task { await level(.eachClip) }
        case .autoLevelPerTrack: Task { await level(.equallyPerTrack) }
        case .levelOverTime: Task { await levelOverTime() }
        case .removeLevelOverTime: removeLevelOverTime()
        case .duck: startDuck()
        case .findSilences: Task { await findSilences() }
        case .syncClip: startSync()
        case .splitStereo: splitStereo()
        case .reduceNoise: reduceNoise()
        case .repairSound: repairSound()
        case .reduceBleed: reduceBleed()
        case .transcribe: transcribeTrack()
        case .useAsVoiceReference: useAsVoiceReference()
        case .restoreOriginal: restoreOriginal()
        }
    }
}
