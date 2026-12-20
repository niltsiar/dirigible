import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The De-ess section (decision 0086): the power switch, the Amount slider (the largest cut, 1 to
/// 40 dB), and the Reduction meter under it. The Details hold the Frequency slider. A take turns the
/// controls off, and so does a session rate that takes no de-ess frequency.
struct DeEssSection: View {
    /// The width of the readout column: the one of the Compressor section, so the readouts of the
    /// popover make one column.
    static let readoutWidth = CompressorSection.readoutWidth
    let model: SessionWindow
    let track: Track
    let sampleRate: Int
    /// The value of a slider drag: the readout follows it before the release edit.
    @State private var draft: TrackDeEss?
    @State private var dragging = false
    @State private var details = false

    private var top: Int? { DeEss.hertzTop(sampleRate: sampleRate) }

    /// The top of the Frequency slider: the top of the stage when it is over the lowest frequency,
    /// else none. A slider of one value has nothing to move, so the Details are not shown.
    static func frequencyTop(sampleRate: Int) -> Int? {
        DeEss.hertzTop(sampleRate: sampleRate).flatMap { $0 > DeEss.hertzRange.lowerBound ? $0 : nil }
    }

    /// The value that the sliders show: the drag value, else the stored value, also over the top of
    /// the slider, else the start value of the power switch.
    private var shown: DeEss {
        (draft ?? track.deess).value ?? top.flatMap { TrackDeEss.off.moved(top: $0)?.value } ?? .standard
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackDeEssTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackDeEssTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            // One grid, so the Frequency row under the Details shares the columns of the face.
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(L10n.trackDeEssAmount.key)
                    slider(
                        amount, in: Double(DeEss.decibelRange.lowerBound)...Double(DeEss.decibelRange.upperBound),
                        label: .trackDeEssAmountLabel, value: L10n.deessAmount(shown.decibels))
                    readout(L10n.deessAmount(shown.decibels))
                }
                GridRow {
                    Text(L10n.trackCompressorReduction.key)
                    ReductionMeterBar(model: model, track: track.id, source: .deess)
                    ReductionMeterReadout(model: model, track: track.id, source: .deess)
                }
                if (draft ?? track.deess).isInactive(sampleRate: sampleRate) {
                    // A Grid sizes the row of an unsized cell at a width of only the column spacing,
                    // so the note is a sized cell; its ideal width of 0 keeps the grid in the popover.
                    Text(L10n.trackDeEssOverLimit.key).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .gridCellColumns(3)
                }
                if let sliderTop = Self.frequencyTop(sampleRate: sampleRate) {
                    DisclosureGroup(isExpanded: $details) {
                    } label: {
                        Text(L10n.episodeDetails.key)
                    }
                    .accessibilityLabel(Text(L10n.trackDeEssDetailsLabel.key))
                    .gridCellColumns(3)
                    if details {
                        GridRow {
                            Text(L10n.trackDeEssFrequency.key)
                            slider(
                                frequency, in: Double(DeEss.hertzRange.lowerBound)...Double(sliderTop),
                                label: .trackDeEssFrequencyLabel, value: L10n.deessFrequency(shown.hertz))
                            readout(L10n.deessFrequency(shown.hertz))
                        }
                    }
                }
            }
        }
        .disabled(!model.canChangeDeEss(track.id) || top == nil)
    }

    private func slider(_ position: Binding<Double>, in range: ClosedRange<Double>, label: L10n, value: String)
        -> some View
    {
        Slider(value: position, in: range) { editing in
            dragging = editing
            if editing { model.endDetailsEdit(track.id) }
            guard !editing, let draft else { return }
            self.draft = nil
            model.commitDeEss(draft, track: track.id)
        }
        .controlSize(.small)
        .accessibilityLabel(Text(label.key))
        .accessibilityValue(Text(verbatim: value))
    }

    /// The font of the EQ gain readout, so the readouts make one column.
    private func readout(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            .frame(width: Self.readoutWidth, alignment: .trailing)
            .accessibilityHidden(true)
    }

    private var amount: Binding<Double> {
        Binding(get: { Double(shown.decibels) }, set: { move(decibels: Int($0.rounded())) })
    }

    private var frequency: Binding<Double> {
        Binding(get: { Double(shown.hertz) }, set: { move(hertz: Int($0.rounded())) })
    }

    /// A drag plays each step with no edit; a key or VoiceOver step is one edit. The slider has no
    /// `step`, which draws a tick for each value, so the position is rounded here.
    private func move(hertz: Int? = nil, decibels: Int? = nil) {
        guard let top else { return }
        if !dragging { model.endDetailsEdit(track.id) }
        let old = draft ?? model.studio?.session.track(track.id)?.deess ?? track.deess
        guard let new = old.moved(hertz: hertz, decibels: decibels, top: top), new != old else { return }
        if dragging {
            draft = new
            model.previewDeEss(new, track: track.id)
        } else {
            model.setDeEss(new, track: track.id)
        }
    }

    private var playing: Binding<Bool> {
        Binding(get: { track.deess.plays(sampleRate: sampleRate) }, set: { model.setDeEssPower($0, track: track.id) })
    }
}
