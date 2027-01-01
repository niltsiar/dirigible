import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline

extension SessionWindow {
    /// Record over Selection (F07): a take over the range of the selection on the tracks that it names, armed or not,
    /// with the pre-roll of the app preference. It saves the typed texts first. A selection that gives no take shows
    /// its alert, and a busy window beeps. On an archived window it runs the unarchive and starts no take.
    func recordSelection() async {
        if idleStudio?.isArchived == true { return unarchiveFirst(then: nil) }
        guard !consentHoldsRecord, let studio = idleStudio else { return beep() }
        endCheckingConsent()
        commitDrafts()
        saveCorrection()
        let (session, revision) = (studio.session, studio.sessionRevision)
        let scope: RecordScope
        do throws(RecordScopeRefusal) {
            scope = try timeline.selection.recordScope(in: session, armed: armed)
        } catch {
            alert = .recordSelection(error)
            return
        }
        let start = await startTake(
            armed: scope.tracks, playhead: scope.range.lowerBound, timed: .fixed(until: scope.range.upperBound),
            preRoll: app?.preRollSeconds ?? PreRollSetting.standard
        ) { [self] in
            // The microphone prompt can wait for minutes, and the user can type in the window meanwhile.
            commitDrafts()
            let now = try? timeline.selection.recordScope(in: studio.session, armed: armed)
            return now == scope && studio.sessionRevision == revision ? nil : .grantChanged
        }
        if case .refused = start { alert = .recordSelectionChanged }
        if start.isBusy { beep() }
    }
}
