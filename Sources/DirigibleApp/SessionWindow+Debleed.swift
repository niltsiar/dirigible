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
        guard let draft = ReduceBleedDraft(selection: timeline.selection, in: studio.session) else { return beep() }
        commitDrafts()
        debleedDraft = draft
    }

    /// Closes the sheet and removes the analysis of its preview, unless a render took it. No clip changes.
    func cancelDebleed() {
        debleedDraft = nil
        guard let studio else { return }
        Task { await studio.closeEffectPreview() }
    }

    /// Preview of the sheet: loops the first clip. A refusal of the alignment shows as a line in the
    /// sheet, and so does a static fault; another fault shows in one line, and VoiceOver reads it.
    func previewDebleed(_ draft: ReduceBleedDraft, listen: Listen) async {
        guard let studio = idleStudio else { return }
        debleedDraft?.refusal = nil
        debleedDraft?.previewFault = nil
        guard let request = draft.request, let clip = draft.previewClip else { return studio.stopEffectPreview() }
        do throws(StudioError) {
            try await studio.startEffectPreview(request, of: clip, among: draft.clips, listen: listen)
        } catch {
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

    /// Reduce Bleed of the sheet: starts the render, which takes the analysis of the preview, and then
    /// closes the sheet, so the close finds no analysis to remove (decision 0087 D12).
    func applyDebleed(_ draft: ReduceBleedDraft) {
        guard importJob == nil, case .open(let studio) = phase, draft.canApply, let request = draft.request else {
            return
        }
        render(draft.clips, request: request, studio: studio, canceled: .debleedCanceled) { [weak self] report, _ in
            self?.showDebleedReport(report)
        }
        cancelDebleed()
    }

    /// VoiceOver hears the counts of a run that changed clips, and "Nothing to change." for a run that
    /// changed none.
    private func showDebleedReport(_ report: ClipRenderReport) {
        guard !report.clips.isEmpty || !report.unchanged.isEmpty else { return }
        let skipped = report.skipped.values
        let text =
            report.clips.isEmpty
            ? L10n.denoiseUnchanged.text
            : L10n.debleedResult(
                reduced: report.clips.count, noGuest: skipped.filter { $0 == .noPair }.count,
                overlap: skipped.filter { $0 == .overlap }.count)
        chrome?.announce(text, .medium)
    }
}
