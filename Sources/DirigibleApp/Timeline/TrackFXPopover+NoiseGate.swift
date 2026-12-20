import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The Noise Gate section (decision 0088): the power switch, the Threshold slider (-80 to -20 dBFS),
/// and the Reduction meter under it. The Details hold the Range slider (1 to 20 dB). A move of a
/// slider turns on an off noise gate. A take turns the controls off.
struct NoiseGateSection: View {
    /// The width of the readout column: the one of the Compressor section, so the readouts of the
    /// popover make one column.
    static let readoutWidth = CompressorSection.readoutWidth
    let model: SessionWindow
    let track: Track
    /// The value of a slider drag: the readout follows it before the release edit.
    @State private var draft: TrackNoiseGate?
    @State private var dragging = false
    @State private var details = false

    /// The value that the sliders show: the drag value, else the stored value, else the start value
    /// of the power switch.
    private var shown: NoiseGate { (draft ?? track.noiseGate).value ?? .standard }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackGateTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackGateTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            // One grid, so the Range row under the Details shares the columns of the face.
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(L10n.trackGateThreshold.key)
                    slider(
                        threshold,
                        in: Double(NoiseGate.thresholds.lowerBound)...Double(NoiseGate.thresholds.upperBound),
                        label: .trackGateThresholdLabel, value: L10n.gateThreshold(shown.threshold)
                    )
                    .help(Text(L10n.trackGateThresholdHelp.key))
                    readout(L10n.gateThreshold(shown.threshold))
                }
                GridRow {
                    Text(L10n.trackCompressorReduction.key)
                    ReductionMeterBar(model: model, track: track.id, source: .gate)
                    ReductionMeterReadout(model: model, track: track.id, source: .gate)
                }
                DisclosureGroup(isExpanded: $details) {
                } label: {
                    Text(L10n.episodeDetails.key)
                }
                .accessibilityLabel(Text(L10n.trackGateDetailsLabel.key))
                .gridCellColumns(3)
                if details {
                    GridRow {
                        Text(L10n.trackGateRange.key)
                        slider(
                            range,
                            in: Double(NoiseGate.ranges.lowerBound)...Double(NoiseGate.ranges.upperBound),
                            label: .trackGateRangeLabel, value: L10n.gateRange(shown.range))
                        readout(L10n.gateRange(shown.range))
                    }
                }
            }
        }
        .disabled(!model.canChangeNoiseGate(track.id))
    }

    private func slider(_ position: Binding<Double>, in range: ClosedRange<Double>, label: L10n, value: String)
        -> some View
    {
        Slider(value: position, in: range) { editing in
            dragging = editing
            if editing { model.endDetailsEdit(track.id) }
            guard !editing, let draft else { return }
            self.draft = nil
            model.commitNoiseGate(draft, track: track.id)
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

    private var threshold: Binding<Double> {
        Binding(get: { Double(shown.threshold) }, set: { move(threshold: Int($0.rounded())) })
    }

    private var range: Binding<Double> {
        Binding(get: { Double(shown.range) }, set: { move(range: Int($0.rounded())) })
    }

    /// A drag plays each step with no edit; a key or VoiceOver step is one edit. The slider has no
    /// `step`, which draws a tick for each value, so the position is rounded here.
    private func move(threshold: Int? = nil, range: Int? = nil) {
        if !dragging { model.endDetailsEdit(track.id) }
        let old = draft ?? model.studio?.session.track(track.id)?.noiseGate ?? track.noiseGate
        guard let new = old.moved(threshold: threshold, range: range), new != old else { return }
        if dragging {
            draft = new
            model.previewNoiseGate(new, track: track.id)
        } else {
            model.setNoiseGate(new, track: track.id)
        }
    }

    private var playing: Binding<Bool> {
        Binding(get: { track.noiseGate.played != nil }, set: { model.setNoiseGatePower($0, track: track.id) })
    }
}
