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
        let _ = model.countInspector()
        if studio.session.transcriptNames.isEmpty {
            empty
        } else {
            VStack(spacing: 0) {
                TranscriptFindRow(model: model)
                followRow
                // The values are read here, so a new revision, a focus request, a timeline change, or the
                // start or end of a job runs `updateNSView`.
                TranscriptPaneText(
                    model: model, studio: studio, revision: studio.sessionRevision,
                    wantsFocus: model.transcriptFollow.focusRequest, selection: model.timeline.selection,
                    canEdit: model.canEdit
                )
                .accessibilityIdentifier("transcript.pane")
                TranscriptLostRow(lost: model.transcriptLost)
            }
        }
    }

    /// The pill of a take over a range is at the trailing end, so it covers no word. The row always has the height of
    /// the pill, so the words to read do not move when the pill comes.
    private var followRow: some View {
        HStack(spacing: 0) {
            followToggle
            if let clock = model.takePillClock(in: .transcript) {
                TakePill(model: model, clock: clock, place: .transcript).padding(.trailing, 8)
            }
        }
        .frame(height: TakePill.Place.transcript.height)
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
    let canEdit: Bool

    func makeNSView(context: Context) -> NSScrollView { TranscriptTextView.scrollView() }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? TranscriptTextView else { return }
        text.model = model
        model.transcriptFollow.pane = text
        text.update(session: studio.session, revision: revision)
        text.show(selection)
        model.transcriptCorrection?.popover?.showNote()
        if wantsFocus { Task { @MainActor [weak text] in text?.takeFocus() } }
    }
}

private struct TranscriptLostRow: View {
    let lost: TranscriptLost

    var body: some View {
        if lost.isShown { TranscriptLostText(line: lost.line).frame(height: 22).padding(.horizontal, 8) }
    }
}

/// One text line, cut at its end. The tooltip and VoiceOver have all of it.
private struct TranscriptLostText: NSViewRepresentable {
    let line: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityIdentifier("transcript.lost")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.stringValue = line
        field.toolTip = line.isEmpty ? nil : line
        field.setAccessibilityElement(!line.isEmpty)
    }
}
