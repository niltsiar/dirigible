import DirigibleAudio
import SwiftUI

/// The progress of a running export, with Cancel and Record (decision 0019). The sheet can hold
/// the key status, so the Record menu item may not reach the window: its button is the Record
/// path. Studio cancels the export when the take checks pass. A package job shows its file count
/// and Cancel, with no Record (decision 0072).
struct ExportSheet: View {
    let model: SessionWindow
    let studio: Studio

    var body: some View {
        if studio.archiveRun != nil { ArchiveSheet(model: model, studio: studio) } else { exportBody }
    }

    private var exportBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: model.sheetTitle).font(.headline)
            ProgressView(value: studio.exportProgress ?? 1).frame(width: 320)
            if let refusal = model.recordRefusal {
                Text(verbatim: L10n.message(for: refusal, session: studio.session)).foregroundStyle(.red)
                    .frame(width: 320, alignment: .leading)
            }
            HStack {
                Button(L10n.transportRecord.key) { Task { await model.record() } }.disabled(!model.canRecord)
                Spacer()
                Button(L10n.sheetExportCancel.key) { model.cancelExport() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
    }
}
