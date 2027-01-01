import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline
import Observation

extension SessionWindow {
    /// Record over Selection (F07): a take over the range of the selection on the tracks that it names, armed or not,
    /// with the pre-roll of the app preference. It saves the typed texts first. A selection that gives no take shows
    /// its alert, and a busy window beeps. On an archived window it runs the unarchive and starts no take.
    func recordSelection() async {
        if idleStudio?.isArchived == true { return unarchiveFirst(then: nil) }
        guard !consentHoldsRecord, !startsRangeTake, let studio = idleStudio else { return beep() }
        endCheckingConsent()
        commitDrafts()
        saveCorrection()
        let (session, revision, selection) = (studio.session, studio.sessionRevision, timeline.selection)
        let scope: RecordScope
        do throws(RecordScopeRefusal) {
            scope = try selection.recordScope(in: session, armed: armed)
        } catch {
            alert = .recordSelection(error)
            return
        }
        startsRangeTake = true
        let preRoll = app?.preRollSeconds ?? PreRollSetting.standard
        let start = await startTake(
            armed: scope.tracks, playhead: scope.range.lowerBound, timed: .fixed(until: scope.range.upperBound),
            preRoll: preRoll
        ) { [self] in
            // The microphone prompt can wait for minutes, and the user can type in the window meanwhile.
            commitDrafts()
            rangePreRoll = preRoll
            let now = try? timeline.selection.recordScope(in: studio.session, armed: armed)
            return now == scope && studio.sessionRevision == revision ? nil : .grantChanged
        }
        startsRangeTake = false
        if case .refused = start { alert = .recordSelectionChanged }
        if start.isBusy { beep() }
        guard case .started(let take) = start else { return }
        followRangeTake(studio, take: take, of: scope, from: selection)
        // The pill makes its row higher, so the text gets its place first.
        window?.contentView?.layoutSubtreeIfNeeded()
        transcriptFollow.pane?.showWords(in: scope.range, on: scope.tracks)
    }

    /// When the take lands, also by a retry in this window, selects its range on the tracks that recorded, in place of
    /// words or clips, which the take replaced. Another range stays, so the next press reads the armed tracks again. A
    /// take with no clip, and a selection that is no longer `selection`, change nothing.
    private func followRangeTake(_ studio: Studio, take: Int, of scope: RecordScope, from selection: Selection) {
        guard self.studio === studio else { return }
        guard studio.transport == .idle, studio.pendingTake == nil else {
            withObservationTracking {
                _ = studio.pendingTake
            } onChange: { [weak self, weak studio] in
                Task { @MainActor in
                    guard let self, let studio else { return }
                    self.followRangeTake(studio, take: take, of: scope, from: selection)
                }
            }
            return
        }
        guard !studio.clipIDs(ofTake: take).isEmpty else { return }
        timeline.rangeTake = take
        guard timeline.selection == selection else { return }
        if let marks = selection.marks { guard case .words = marks.records else { return } }
        timeline.selection = .range(
            Marks(inPoint: scope.range.lowerBound, outPoint: scope.range.upperBound, tracks: Set(scope.tracks)))
    }
}
