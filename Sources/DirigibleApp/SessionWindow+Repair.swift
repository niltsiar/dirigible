import DirigibleAudio
import DirigibleCore
import Foundation

/// The result of the last Repair Sound, for its banner (decision 0064 D4): the clips that moved,
/// and, for a de-clip, the clips that had a clipped run and the largest level drop of those clips
/// in whole dB.
struct RepairResult: Equatable {
    let clips: Int
    let declip: Bool
    /// True when the request also holds the rumble.
    let others: Bool
    let repaired: Int
    let drop: Int
}

extension RepairResult {
    init(_ report: ClipRenderReport) {
        let found = report.repairs.values.filter { $0.runs > 0 }
        self.init(
            clips: report.clips.count, declip: report.treatment.declip != nil,
            others: report.treatment.rumble != nil, repaired: found.count,
            drop: Int((found.map(\.levelDrop).max() ?? 0).rounded()))
    }
}

/// The result of the last Repair Sound, the session revision after it, and the number of its run,
/// so each run gives a new banner key.
struct RepairReportShown: Equatable {
    let result: RepairResult
    let revision: Int
    let press: Int
}

/// Tools > Repair Sound... (decision 0064): the item opens the sheet on the clips of the selection;
/// its Repair button is the blocking run of Reduce Noise.
extension SessionWindow {
    /// Opens the sheet on the clips of the selection, whatever their track roles. A selection with
    /// no clip beeps. With a dialog, it does nothing.
    func repairSound() {
        guard importJob == nil, !dialogShowing, let studio = idleStudio else { return }
        let clips = denoiseClips(in: studio.session)
        guard !clips.isEmpty else { return beep() }
        commitDrafts()
        repairDraft = RepairDraft(clips: clips, sampleRate: studio.session.sampleRate, defaults: app?.defaults)
    }

    /// Cancel of the sheet: stops the preview, removes the bleed analysis of a Preview of a de-clip on
    /// a debleeded clip, and closes the sheet. No clip changes.
    func cancelRepair() {
        studio?.stopEffectPreview()
        if let studio { Task { await studio.closeEffectPreview() } }
        repairDraft = nil
    }

    /// Preview of the sheet: loops the first clip with the checked repairs. A fault shows in one
    /// line in the sheet, as in Reduce Noise. With the sheet closed, it does nothing.
    func previewRepair(_ draft: RepairDraft, listen: Listen) async {
        guard repairDraft != nil else { return }
        await preview(draft.request, of: draft.previewClip, among: draft.clips, listen: listen) {
            if self.repairDraft?.previewFault != $0 { self.repairDraft?.previewFault = $0 }
        }
    }

    /// Repair of the sheet: closes it and renders the clips with the checked repairs, with the values
    /// kept for the next open. At the end, VoiceOver hears the count, and a banner names the level drop
    /// of a de-clip or says that no clipped peak was found (`showRepairReport`). Another error shows the
    /// alert, also the busy refusal of a studio that started another job while the sheet was open. The
    /// render removes the bleed analysis of a Preview before its space check, so the sheet closes with
    /// no close of it.
    func applyRepair(_ draft: RepairDraft) {
        guard importJob == nil, case .open(let studio) = phase, let request = draft.request,
            !draft.clips.isEmpty
        else { return }
        repairDraft = nil
        debleedReport = nil
        draft.remember(in: app?.defaults)
        render(draft.clips, request: request, name: .repairSound, studio: studio, canceled: .repairCanceled) {
            [weak self] report, revision in self?.showRepairReport(report, revision: revision)
        }
        studio.stopEffectPreview()
    }

    /// The announcement and the banners of a run at the session revision `revision`. A clip that the
    /// render skipped has a stored bleed level that cannot render again (decision 0087 D4): a warning
    /// banner names the count of such clips, as after Reduce Bleed.
    func showRepairReport(_ report: ClipRenderReport, revision: Int) {
        denoisePresses += 1
        if !report.skipped.isEmpty {
            let skipped = report.skipped.values
            debleedReport = DebleedReportShown(
                text: L10n.debleedResult(
                    reduced: nil, noGuest: skipped.count { $0 == .noPair }, overlap: skipped.count { $0 == .overlap },
                    drift: skipped.count { $0 == .noDriftFit }),
                warns: true, revision: revision, press: denoisePresses)
        }
        guard !report.clips.isEmpty || !report.unchanged.isEmpty else { return }
        let result = RepairResult(report)
        let done = L10n.repairDone(result)
        if !done.isEmpty { chrome?.announce(done, .medium) }
        if !L10n.repairResult(result).isEmpty {
            repairReport = RepairReportShown(result: result, revision: revision, press: denoisePresses)
        }
    }
}
