import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import SwiftUI

/// The Transcript tab: the text of the transcripts of the session, for reading.
struct TranscriptPane: View {
    let model: SessionWindow
    let studio: Studio

    var body: some View {
        if studio.session.transcriptNames.isEmpty {
            empty
        } else {
            VStack(spacing: 0) {
                TranscriptFindRow(model: model)
                followToggle
                // The values are read here, so a new revision, a focus request, or a timeline change
                // runs `updateNSView`.
                TranscriptPaneText(
                    model: model, studio: studio, revision: studio.sessionRevision,
                    wantsFocus: model.transcriptFollow.focusRequest, selection: model.timeline.selection
                )
                .accessibilityIdentifier("transcript.pane")
            }
        }
    }

    /// The state of the follow at all times (P18), apart from View > Automatic Scroll.
    private var followToggle: some View {
        Toggle(
            L10n.transcriptFollow.key,
            isOn: Binding(
                get: { model.transcriptFollow.isOn }, set: { _ in model.toggleTranscriptFollow() })
        )
        .toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4)
        .accessibilityIdentifier("transcript.follow")
    }

    /// With no transcript: the title, the hint, and two buttons, each with the state of its command (P2).
    private var empty: some View {
        VStack(spacing: 8) {
            Spacer()
            Text(L10n.transcriptEmptyTitle.key).font(.title3).foregroundStyle(.tertiary)
            Text(L10n.transcriptEmptyHint.key).font(.system(size: 11)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(L10n.menuToolsTranscribe.key) { model.run(.transcribe) }
                .buttonStyle(.borderedProminent).controlSize(.small).disabled(!model.isOn(.transcribe))
            Button(L10n.menuFileImportTranscript.key) { model.run(.importTranscript) }
                .controlSize(.small).disabled(!model.isOn(.importTranscript))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TranscriptPaneText: NSViewRepresentable {
    let model: SessionWindow
    let studio: Studio
    let revision: Int
    let wantsFocus: Bool
    let selection: Selection

    func makeNSView(context: Context) -> NSScrollView { TranscriptTextView.scrollView() }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? TranscriptTextView else { return }
        text.model = model
        model.transcriptFollow.pane = text
        text.update(session: studio.session, revision: revision)
        text.show(selection)
        if wantsFocus { Task { @MainActor [weak text] in text?.takeFocus() } }
    }
}
