import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation
import Observation

/// The actions of the session window and the rules that turn them on (decision 0014). Each
/// action maps to a `Studio` call.
extension SessionWindow {
    /// The studio of an open window, also while a close waits for it.
    var studio: Studio? {
        switch phase {
        case .open(let studio): studio
        case .closing(let studio, _): studio
        case .opening, .failed, .closed: nil
        }
    }

    /// A take starts or records: a close or a quit asks first.
    var isTakeRunning: Bool {
        guard let studio else { return false }
        if case .recording = studio.transport { return true }
        return studio.isStarting
    }

    /// True from the start of a take in the Studio to the end of its finalize. A Stop can come before the
    /// start replies.
    var holdsTake: Bool {
        if case .finalizing? = studio?.transport { return true }
        return isTakeRunning
    }

    /// The studio when it takes a command: open, no take, no start.
    var idleStudio: Studio? {
        guard case .open(let studio) = phase, studio.isIdle else { return nil }
        return studio
    }

    /// Off while the export question or the save panel shows: one Cancel frees it, and a take
    /// would drop the typed name. On while the media check or the export runs (decision 0019).
    /// Off while an agent record request waits or starts (decision 0048), not while the app
    /// checks it (decision 0050).
    var canRecord: Bool {
        guard !consentHoldsRecord, takeRefusal == nil, let studio = idleStudio else { return false }
        return studio.session.tracks.contains { armed.contains($0.id) }
    }

    /// Why a take cannot start now, or nil: `takeRules`, or a start that waits, for example for the
    /// microphone prompt.
    private var takeRefusal: RecordStart? { takeRules ?? (agentRecord.start == nil ? nil : .busy(.task)) }

    /// The rules of `canRecord` that the consent sheet also keeps (no armed track is needed). The one
    /// owner of these rules.
    private var takeRules: RecordStart? {
        guard case .open(let studio) = phase else { return .closed }
        // The reply of a Quit that waits for a second copy ends the app (decision 0082).
        guard app?.terminating != true else { return .busy(.quit) }
        guard exportStep == nil || exportStep == .checking else { return .busy(.dialog) }
        guard studio.isIdle, studio.pendingTake == nil else { return .busy(.task) }
        return nil
    }

    /// The armed tracks with a route, in session order: the tracks that a take records.
    var armedWithRoute: [TrackID] {
        studio?.session.tracks.filter { armed.contains($0.id) && $0.route != nil }.map(\.id) ?? []
    }

    var canStop: Bool {
        guard case .open(let studio) = phase, case .recording = studio.transport else { return false }
        return true
    }

    /// The sheet of an export or a package job. A take hides it: its own export can be held on a disk
    /// that hangs, and the sheet would cover the take (decision 0019).
    var showsExportSheet: Bool {
        guard let studio, !canStop else { return false }
        return studio.exportProgress != nil || studio.archiveRun != nil
    }

    /// Input Levels: only in the open phase, like the other Record items.
    var canMonitor: Bool {
        if case .open = phase { return true }
        return false
    }

    var canRetry: Bool { idleStudio?.pendingTake != nil }
    var canEdit: Bool { idleStudio != nil }
    /// True when a field can take a text: an archived session refuses each edit (decision 0072).
    var canType: Bool { canEdit && studio?.isArchived == false }
    var canUndo: Bool { idleStudio?.canUndo == true }
    var canRedo: Bool { idleStudio?.canRedo == true }

    /// The studio when M, S, the fader, or a Track volume item can act: idle, or while a take
    /// records and no settle runs (decision 0039).
    private var mixStudio: Studio? {
        guard case .open(let studio) = phase, studio.canChangeMix else { return nil }
        return studio
    }

    var canMix: Bool { mixStudio != nil }

    /// Command-R. The library reads the microphone access; the app requests it (decision 0013).
    /// It commits the drafts first, also when no track is armed. `startTake` keeps the other rules
    /// of `canRecord`. With `preRoll` (whole seconds), the Player plays the take mix first
    /// (decision 0070); its item is never disabled, so with no armed track or a consent hold, it beeps.
    /// On an archived window it runs the unarchive and starts no take.
    func record(preRoll: Int? = nil) async {
        if idleStudio?.isArchived == true { return unarchiveFirst(then: nil) }
        commitDrafts()
        guard !consentHoldsRecord, let tracks = studio?.session.tracks.map(\.id).filter(armed.contains), !tracks.isEmpty
        else {
            if preRoll != nil { beep() }
            return
        }
        endCheckingConsent()
        saveCorrection()
        if await startTake(armed: tracks, playhead: nil, preRoll: preRoll).isBusy { beep() }
    }

    /// P: a take with the pre-roll length of the app preference.
    func recordPreRoll() async {
        await record(preRoll: app?.preRollSeconds ?? PreRollSetting.standard)
    }

    /// The take start of Command-R and of the consent sheet (decision 0048). With no `playhead`,
    /// the take starts at the Studio playhead; a play stops first (decision 0016). With
    /// `timed`, the Studio stops the take at its length. A refusal shows its alert, but a busy
    /// refusal shows none: the caller gives its signal, so no alert covers a live take.
    /// `takeRules` and `check` run before each Studio start, also after the microphone prompt: a refusal of
    /// `check` starts no take of an agent. A Close or a Quit during the prompt drops the start, also when the
    /// user then cancels it (`closeConsent`).
    func startTake(
        armed: [TrackID], playhead: Frames?, timed: TimedTake? = nil, preRoll: Int? = nil,
        check: (() -> RecordAnswer?)? = nil
    ) async -> RecordStart {
        commitDrafts()
        if let refusal = takeRefusal { return refusal }
        guard let studio = idleStudio else { return .closed }
        rangePreRoll = nil
        // The take form removes the name field, so its focus change cannot end a rename with no
        // typed text (run 2026-10-11-ui-polish-header code gate 1).
        renamingTrack = nil
        let start = UUID()
        agentRecord.start = start
        defer { if agentRecord.start == start { agentRecord.start = nil } }
        var take: Int?
        var refusal: RecordStart?
        do throws(StudioError) {
            try await withMicrophoneAccess(studio) { () async throws(StudioError) in
                refusal =
                    agentRecord.start == start ? takeRules ?? check?().map(RecordStart.refused) : RecordStart.closed
                if refusal != nil { return }
                commitDrafts()
                if let timed {
                    take = try await studio.startRecording(
                        armed: armed, playhead: playhead, for: timed, preRoll: preRoll)
                    return
                }
                try await studio.startRecording(armed: armed, playhead: playhead, preRoll: preRoll)
                // Read with no await after the start: a stop can end the take soon after it.
                switch studio.transport {
                case .recording(let number), .finalizing(let number): take = number
                default: break
                }
            }
            // The body does not run when the window changed, or a Quit began, during the microphone prompt.
            guard let take else { return refusal ?? takeRules ?? .closed }
            endModelFileWorkForTake()
            clearExportBanners()
            levelReport = nil
            denoiseReport = nil
            repairReport = nil
            debleedReport = nil
            rideReport = nil
            voiceMatchReport = nil
            duckReport = nil
            consentExpired = nil
            return .started(take: take)
        } catch let error where studio.exportProgress != nil {
            // A refused start keeps the export, and its sheet hides a window alert until the end.
            recordRefusal = error
            return .failed(error)
        } catch .microphoneAccess(let access) {
            alert = .microphone(access)
            return .failed(.microphoneAccess(access))
        } catch .busy {
            return .failed(.busy)
        } catch {
            alert = .error(error)
            return .failed(error)
        }
    }

    /// A finalize error keeps the take pending, and the take banner shows it. A writer that did
    /// not stop also gets an alert (`followTakeError`).
    func stop() async {
        guard canStop else { return }
        try? await studio?.stopRecording()
    }

    /// Shows an alert when `takeError` of `studio` becomes `.writerDidNotStop`, for each stop:
    /// Stop, Space, and the stops of the Studio. The take stays pending until Retry Finalize
    /// (decision 0030).
    func followTakeError(_ studio: Studio) {
        let before = studio.takeError
        withObservationTracking {
            _ = studio.takeError
        } onChange: { [weak self, weak studio] in
            Task { @MainActor in
                guard let self, let studio, self.studio === studio else { return }
                if studio.takeError != before, case .writerDidNotStop(let name)? = studio.takeError {
                    self.alert = .error(.writerDidNotStop(name))
                }
                self.followTakeError(studio)
            }
        }
    }

    func retry() async {
        commitDrafts()
        guard canRetry else { return }
        // The finalize removes the name field, as in record().
        renamingTrack = nil
        try? await idleStudio?.retryFinalize()
        await refreshPendingSpace()
    }

    func undo() { perform { studio throws(StudioError) in try studio.undo() } }
    func redo() { perform { studio throws(StudioError) in try studio.redo() } }

    func addTrack() {
        edit(ripple: false, name: .addTrack) { s throws(SessionError) in
            try s.addTrack(name: L10n.trackDefaultName.format(s.tracks.count + 1), layout: .mono)
        }
    }

    /// Starts the rename of `track`: its name field takes the text focus. During a take the name
    /// is read-only, so it does nothing. An archived session unarchives first.
    func startRename(_ track: TrackID) {
        if holdsTake { return }
        guard canEdit, let studio else { return beep() }
        guard let row = studio.session.tracks.firstIndex(where: { $0.id == track }) else { return }
        if studio.isArchived { return unarchiveFirst { [weak self] in self?.startRename(track) } }
        renamingTrack = track
        timelineView?.headers.host.focusName(row: row)
    }

    /// Saves the typed name of the track. The draft goes also when the rename is refused, so
    /// the field shows the saved name again. The rename of the track ends, also with no draft.
    func commitName(_ track: TrackID) {
        if renamingTrack == track { renamingTrack = nil }
        guard let name = drafts.removeValue(forKey: track), idleStudio?.session.track(track)?.name != name else {
            return
        }
        edit(ripple: false, name: .renameTrack) { s throws(SessionError) in try s.renameTrack(track, to: name) }
    }

    /// Saves each typed name and the typed values of the Inspector and the EQ Details, also with the
    /// focus still in its field, and ends the open name field of an index row and of the Bins list.
    /// Each start of a job or a take calls it in the turn in which it makes the studio busy (decision
    /// 0014), and a command that reads the names calls it first (`TimelineCommand.savesNames`). The
    /// other commands commit only those values; Remove Track drops the name drafts of its tracks. A
    /// refused episode or marker draft stays: Archive Session, Close, and Quit stop on it
    /// (`holdsRefusedText`), and the other actions go on without it.
    func commitDrafts() {
        finishRowEdit(save: true)
        finishBinRename(save: true)
        for track in drafts.keys { commitName(track) }
        commitValues()
    }

    /// The check of Archive Session, Close, and Quit: a refused episode draft, marker draft, or correction
    /// stops them. The order counts, because a check can move the focus.
    func holdsRefusedText() -> Bool {
        holdsRefusedEpisode() || holdsRefusedMarker() || holdsRefusedCorrection()
    }

    /// Ends each open EQ Details edit, then saves the typed values of the Inspector. An Inspector
    /// field that loses the focus calls `commitInspector()` alone: the focus can go to an EQ field,
    /// whose edit starts at that moment.
    func commitValues() {
        for track in detailsDrafts.keys { endDetailsEdit(track) }
        commitInspector()
    }

    /// A route sets the layout of its channels, and it arms the track.
    func setRoute(_ channels: Route.Channels?, device: InputDevice?, track: TrackID) {
        guard let channels, let device else {
            edit(ripple: false) { s throws(SessionError) in try s.setRoute(nil, track: track) }
            armed.remove(track)
            return
        }
        let route = Route.device(uid: device.uid, channels: channels)
        edit(ripple: false) { s throws(SessionError) in try s.setLayout(channels.layout, route: route, track: track) }
        if idleStudio?.session.track(track)?.route == route { armed.insert(track) }
    }

    /// Runs the edit on an idle studio. Nil when the studio is not idle (no alert), or after a
    /// throw (with its alert). A `ripple` that Studio refuses under a pending or split take beeps. `name` is
    /// the command in the Undo and Redo titles, or nil for the plain title.
    @discardableResult func edit<Result>(
        ripple: Bool, name: History.Name? = nil, _ body: (inout Session) throws(SessionError) -> Result
    ) -> Result? {
        guard let studio = idleStudio else { return nil }
        do throws(StudioError) {
            return try studio.edit(ripple: ripple, name: name, body)
        } catch .rippleBlocked {
            beep()
            return nil
        } catch {
            alert = .refusing(error, in: studio.session)
            return nil
        }
    }

    /// Applies a mix change as one edit, also while a take records. False when the studio refuses
    /// it (no alert for a busy studio) or after a throw (with its alert). `revision`: see
    /// `Studio.changeMix(_:joining:)`.
    @discardableResult func changeMix(_ change: TrackMixChange, joining revision: Int? = nil) -> Bool {
        guard let studio = mixStudio else { return false }
        do throws(StudioError) {
            try studio.changeMix(change, joining: revision)
            return true
        } catch {
            alert = .refusing(error, in: studio.session)
            return false
        }
    }

    private func perform(_ action: (Studio) throws(StudioError) -> Void) {
        guard let studio = idleStudio else { return }
        do { try action(studio) } catch { alert = .error(error) }
    }
}
