import DirigibleAudio
import DirigibleCore
import SwiftUI

/// Tools > Reduce Bleed... (decision 0087 D8), in the pattern of Repair Sound: the Reference popup, the
/// Strength slider, the lines of a fault or a finding, Preview with Result and Removed Sound, and the
/// buttons. Return is Reduce Bleed, Escape is Cancel, and Space starts or stops Preview. The values
/// live in `model.debleedDraft`, so a refusal of a Preview reaches the buttons.
struct ReduceBleedSheet: View {
    let model: SessionWindow
    let studio: Studio
    let initial: ReduceBleedDraft
    @State private var listen = Listen.result

    init(model: SessionWindow, studio: Studio, draft: ReduceBleedDraft) {
        (self.model, self.studio, initial) = (model, studio, draft)
    }

    private var draft: ReduceBleedDraft { model.debleedDraft ?? initial }
    private var previewing: Bool { studio.effectPreviewState != .stopped }

    private func edit(_ change: (inout ReduceBleedDraft) -> Void) {
        guard var draft = model.debleedDraft else { return }
        change(&draft)
        model.debleedDraft = draft
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: draft.title()).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow(alignment: .firstTextBaseline) {
                    Text(L10n.sheetDebleedReference.key).gridColumnAlignment(.leading)
                    referencePopup
                }
                GridRow(alignment: .center) {
                    Text(L10n.sheetDebleedStrength.key)
                    strengthSlider
                }
            }
            note(L10n.sheetDebleedHelp.text)
            if draft.showsDeviceCaption { note(L10n.sheetDebleedDevice.text) }
            if let line = draft.staticFault ?? draft.finding { note(line.text) }
            Divider()
            preview
            if let fault = draft.previewFault { note(fault) }
            HStack {
                Spacer()
                Button(L10n.alertCancel.key) { model.cancelDebleed() }.keyboardShortcut(.cancelAction)
                Button(L10n.sheetDebleedApply.key) { model.applyDebleed(draft) }
                    .keyboardShortcut(.defaultAction).disabled(!draft.canApply)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onKeyPress(.space) {
            togglePreview()
            return .handled
        }
        .onChange(of: draft.request) { restartPreview() }
        .onChange(of: listen) { restartPreview() }
        .onChange(of: studio.effectPreviewState) { old, new in
            if old == .updating, new == .playing { model.chrome?.announce(L10n.sheetDenoisePlaying.text, .medium) }
        }
    }

    /// The tracks that can be the reference, app tracks first. With no track chosen, the popup shows one
    /// empty row so that its selection has a tag.
    private var referencePopup: some View {
        Picker(
            L10n.sheetDebleedReference.key,
            selection: Binding(get: { draft.reference }, set: { track in edit { $0.select(track) } })
        ) {
            if draft.reference == nil { Text(verbatim: "").tag(TrackID?.none) }
            ForEach(draft.references, id: \.track) { Text(verbatim: $0.name).tag(Optional($0.track)) }
        }
        .labelsHidden().fixedSize()
        .disabled(draft.references.isEmpty)
    }

    private var strengthSlider: some View {
        let shown = "\(draft.strength) \(L10n.inspectorDecibels.text)"
        let range = ReduceBleedDraft.strengths
        return HStack {
            Slider(
                value: Binding(get: { Double(draft.strength) }, set: { value in edit { $0.strength = Int(value) } }),
                in: Double(range.lowerBound)...Double(range.upperBound), step: 1
            )
            .accessibilityLabel(Text(L10n.sheetDebleedStrength.key))
            .accessibilityValue(Text(verbatim: shown))
            Text(verbatim: shown).monospacedDigit().frame(width: 72, alignment: .trailing)
        }
    }

    private var preview: some View {
        HStack {
            Button {
                togglePreview()
            } label: {
                Text(previewTitle.key)
            }
            .disabled(!draft.canPreview)
            Picker(L10n.sheetDenoiseListen.key, selection: $listen) {
                Text(L10n.sheetDenoiseResult.key).tag(Listen.result)
                Text(L10n.sheetDenoiseRemoved.key).tag(Listen.removedSound)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(!draft.canPreview)
        }
    }

    private var previewTitle: L10n {
        switch studio.effectPreviewState {
        case .stopped: .sheetDenoisePreview
        case .updating: .sheetDenoiseUpdating
        case .playing: .sheetDenoiseStop
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func togglePreview() {
        if previewing { studio.stopEffectPreview() } else if draft.canPreview { restartPreview(force: true) }
    }

    /// A change of the reference, the Strength, or the listen mode swaps the window of a running preview.
    private func restartPreview(force: Bool = false) {
        guard force || previewing else { return }
        let (draft, listen) = (draft, listen)
        Task { await model.previewDebleed(draft, listen: listen) }
    }
}
