import DirigibleAudio
import DirigibleCore
import Foundation

/// Tools > Reduce Bleed... (decision 0087 D8): the item opens the sheet on the clips of the selection;
/// its Reduce Bleed button is a blocking studio run, as Repair Sound.
extension SessionWindow {
    /// Opens the sheet on the clips of the selection. A selection with no clip beeps. With a dialog,
    /// it does nothing.
    func reduceBleed() {
        guard importJob == nil, !dialogShowing, let studio = idleStudio else { return }
        guard let draft = ReduceBleedDraft(selection: timeline.selection, in: studio.session, map: studio.takeMap.map)
        else { return beep() }
        commitDrafts()
        debleedDraft = draft
    }

    /// Cancel of the sheet: stops the preview, closes the sheet, and removes the analysis of the preview,
    /// unless a render took it. No clip changes.
    func cancelDebleed() {
        studio?.stopEffectPreview()
        debleedDraft = nil
        cancelDebleedAnalysis()
    }

    /// Cancel of the analysis of a Preview: stops the Preview, stops the analysis job, and removes its
    /// folder. The next Preview runs the analysis again.
    func cancelDebleedAnalysis() {
        guard let studio else { return }
        Task { await studio.closeEffectPreview() }
    }

    /// Preview of the sheet: loops the first clip. A refusal of the alignment shows as a line in the
    /// sheet, and so does a static fault; another fault shows in one line, and VoiceOver reads it. With
    /// the sheet closed, it does nothing. A refusal or a fault of a reference that the popup no longer
    /// shows gives no line.
    func previewDebleed(_ draft: ReduceBleedDraft, listen: Listen) async {
        guard debleedDraft != nil, let studio = idleStudio else { return }
        debleedDraft?.refusal = nil
        debleedDraft?.previewFault = nil
        guard let request = draft.request, let clip = draft.previewClip else { return studio.stopEffectPreview() }
        do throws(StudioError) {
            try await studio.startEffectPreview(request, of: clip, among: draft.clips, listen: listen)
        } catch {
            guard debleedDraft?.reference == draft.reference else { return }
            if case .clipRender(.debleed(let refusal)) = error {
                debleedDraft?.refusal = refusal
                chrome?.announce(L10n.debleedLine(refusal).text, .medium)
            } else {
                let message = L10n.message(for: error, session: studio.session)
                debleedDraft?.previewFault = message
                chrome?.announce(L10n.sheetDenoisePreviewFailed.format(message), .medium)
            }
        }
    }

    /// Reduce Bleed of the sheet: starts the render, which takes the analysis of the preview, also with
    /// its job running, and removes it at each end. The sheet closes and the loop stops with no close
    /// of the analysis, so the render is its one owner (decision 0087 D12).
    func applyDebleed(_ draft: ReduceBleedDraft) {
        guard importJob == nil, case .open(let studio) = phase, draft.canApply, let request = draft.request else {
            return
        }
        debleedReport = nil
        render(
            draft.clips, request: request, name: .reduceBleed, studio: studio, canceled: .debleedCanceled,
            refused: { [weak self] in self?.showDebleedFinding($0) ?? false },
            show: { [weak self] report, revision in self?.showDebleedReport(report, revision: revision) })
        debleedDraft = nil
        studio.stopEffectPreview()
    }

    /// The banner of a render that met a finding of the alignment: no bleed, no drift fit, or a device
    /// reference that holds the host. True when it showed the finding. Another error shows its alert.
    func showDebleedFinding(_ error: StudioError) -> Bool {
        guard case .clipRender(.debleed(let refusal)) = error, refusal.isFinding, let studio else { return false }
        denoisePresses += 1
        debleedReport = DebleedReportShown(
            text: L10n.debleedLine(refusal).text, warns: true, revision: studio.sessionRevision,
            press: denoisePresses)
        return true
    }

    /// The banner of a run that changed or skipped clips names its counts, also with 0 reduced clips,
    /// and one that changed and skipped none says "Nothing to change.". A banner of a run that
    /// skipped a clip is a warning.
    func showDebleedReport(_ report: ClipRenderReport, revision: Int) {
        guard !report.clips.isEmpty || !report.unchanged.isEmpty || !report.skipped.isEmpty else { return }
        let skipped = report.skipped.values
        denoisePresses += 1
        debleedReport = DebleedReportShown(
            text: report.clips.isEmpty && skipped.isEmpty
                ? L10n.denoiseUnchanged.text
                : L10n.debleedResult(
                    reduced: report.clips.count, noGuest: skipped.count { $0 == .noPair },
                    overlap: skipped.count { $0 == .overlap }, drift: skipped.count { $0 == .noDriftFit }),
            warns: !skipped.isEmpty, revision: revision, press: denoisePresses)
    }
}

/// The text of the last Reduce Bleed run for its banner, the session revision after it, and the number of
/// its run, so each run gives a new banner key.
struct DebleedReportShown: Equatable {
    let text: String
    let warns: Bool
    let revision: Int
    let press: Int
}
