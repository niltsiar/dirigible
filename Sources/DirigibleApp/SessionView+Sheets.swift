import DirigibleAudio
import SwiftUI

/// The sheets of Tools > Repair Sound... (decision 0064) and Tools > Reduce Bleed... (decision 0087).
/// Only their buttons close them. Each is a function of its own, so the compiler type-checks the
/// body of `SessionView` in reasonable time.
extension SessionView {
    func repairSheet(_ studio: Studio) -> some View {
        Color.clear.sheet(isPresented: Binding(get: { model.repairDraft != nil }, set: { _ in })) {
            if let draft = model.repairDraft { RepairSheet(model: model, studio: studio, draft: draft) }
        }
    }

    func debleedSheet(_ studio: Studio) -> some View {
        Color.clear.sheet(isPresented: Binding(get: { model.debleedDraft != nil }, set: { _ in })) {
            if let draft = model.debleedDraft { ReduceBleedSheet(model: model, studio: studio, draft: draft) }
        }
    }
}

extension SessionWindow {
    /// A sheet of a tool, the list of unused files, or the list of Correct All shows, or waits behind another sheet.
    var draftShowing: Bool {
        takeTimeDraft != nil || duckDraft != nil || syncDraft != nil || denoiseDraft != nil || repairDraft != nil
            || debleedDraft != nil || transcribe.draft != nil || unusedFiles != nil
            || transcriptCorrection?.list != nil
    }
}
