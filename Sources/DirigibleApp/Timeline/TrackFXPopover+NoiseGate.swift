import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The Noise Gate section (decision 0088): the power switch, the Threshold slider (-80 to -20 dBFS),
/// and the Reduction meter under it. The Details hold the Range slider (1 to 20 dB). A move of a
/// slider turns on an off noise gate. A take turns the controls off.
struct NoiseGateSection: View {
    let model: SessionWindow
    let track: Track
    /// The value of a slider drag: the readout follows it before the release edit.
    @State private var thresholdDrag: Int?
    @State private var rangeDrag: Int?
    /// The session noise gate just before the last slider edit, for the reset of a double-click.
    @State private var before: TrackNoiseGate?
    @State var details = false

    /// The value that the sliders show: the stored value, else the start value of the power switch.
    private var shown: NoiseGate { track.noiseGate.value ?? .standard }

    /// The noise gate at the time of a slider edit. An agent edit is in the session before `track`
    /// has it.
    private var sessionGate: TrackNoiseGate { model.studio?.session.track(track.id)?.noiseGate ?? track.noiseGate }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackGateTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackGateTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                EffectRow(title: L10n.trackGateThreshold.text, slider: threshold)
                ReductionRow(model: model, track: track.id, source: .gate)
                DisclosureGroup(isExpanded: $details) {
                } label: {
                    Text(L10n.episodeDetails.key)
                }
                .accessibilityLabel(Text(L10n.trackGateDetailsLabel.key))
                if details { EffectRow(title: L10n.trackGateRange.text, slider: range) }
            }
        }
        .disabled(!model.canChangeNoiseGate(track.id))
    }

    private var threshold: EffectSlider {
        EffectSlider(
            scale: .threshold, value: shown.threshold, used: track.noiseGate != .off,
            plays: track.noiseGate.played != nil, label: L10n.trackGateThresholdLabel.text,
            hint: L10n.trackGateThresholdHelp.text, text: { L10n.gateThreshold($0) },
            edits: edits(
                { $0.sliding(threshold: $1) },
                reset: {
                    model.resetNoiseGate(
                        threshold: EffectScale.threshold.start, track: track.id, joining: $0, before: before)
                }),
            drag: $thresholdDrag)
    }

    private var range: EffectSlider {
        EffectSlider(
            scale: .gateRange, value: shown.range, used: track.noiseGate != .off,
            plays: track.noiseGate.played != nil, label: L10n.trackGateRangeLabel.text,
            text: { L10n.gateRange($0) },
            edits: edits(
                { $0.sliding(range: $1) },
                reset: {
                    model.resetNoiseGate(
                        range: EffectScale.gateRange.start, track: track.id, joining: $0, before: before)
                }),
            drag: $rangeDrag)
    }

    /// Each edit ends the Details edit of the EQ first (`endDetailsEdit`).
    private func edits(
        _ slide: @escaping (TrackNoiseGate, Int) -> TrackNoiseGate, reset: @escaping (Int?) -> Void
    ) -> EffectSliderEdits {
        EffectSliderEdits(
            preview: { value in
                model.endDetailsEdit(track.id)
                model.previewNoiseGate(slide(sessionGate, value), track: track.id)
            },
            commit: { value in
                model.endDetailsEdit(track.id)
                let old = sessionGate
                before = old
                guard model.commitNoiseGate(slide(old, value), track: track.id) else { return nil }
                return model.studio?.sessionRevision
            },
            reset: reset)
    }

    private var playing: Binding<Bool> {
        Binding(get: { track.noiseGate.played != nil }, set: { model.setNoiseGatePower($0, track: track.id) })
    }
}
