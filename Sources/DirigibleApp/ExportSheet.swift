import AppKit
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
        Group {
            if studio.archiveRun != nil { ArchiveSheet(model: model, studio: studio) } else { exportBody }
        }
        .background { PassingSheetMark(kind: .progress) }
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

/// Marks the window of a sheet that a state of the window opens and closes. AppKit keeps such a sheet
/// attached after its state ends, and an agent call in that time must not read it as a dialog
/// (`SessionWindow.dialogCause`).
struct PassingSheetMark: NSViewRepresentable {
    enum Kind: String {
        case progress, consent

        /// The kind of `sheet`, or nil for a sheet with no mark.
        @MainActor init?(_ sheet: NSWindow?) {
            guard let id = sheet?.identifier?.rawValue else { return nil }
            self.init(rawValue: id)
        }
    }

    let kind: Kind

    func makeNSView(context: Context) -> NSView { MarkView(kind) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class MarkView: NSView {
        private let kind: Kind

        init(_ kind: Kind) {
            self.kind = kind
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("no coder") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        }
    }
}
