import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The Compressor section (decision 0084 D7): the power switch, one "Compression" dial with no
/// unit, and the gain-reduction meter under it. A take turns the controls off.
struct CompressorSection: View {
    /// The width of the readout column, for the dial and the meter.
    static let readoutWidth = 58.0
    let model: SessionWindow
    let track: Track
    /// The value of a dial drag: the readout follows it before the release edit.
    @State private var draft: TrackCompressor.Amount?
    @State private var dragging = false

    private var shown: TrackCompressor.Amount { draft ?? track.compressor.amount ?? .speech }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackCompressorTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackCompressorTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(L10n.trackCompressorDial.key)
                    dial
                    // The font of the EQ gain readout, so the readouts make one column.
                    Text(verbatim: String(shown.value)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: Self.readoutWidth, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                GridRow {
                    Text(L10n.trackCompressorReduction.key)
                    ReductionMeterBar(model: model, track: track.id, source: .compressor)
                    ReductionMeterReadout(model: model, track: track.id, source: .compressor)
                }
            }
        }
        .disabled(!model.canChangeCompressor(track.id))
    }

    private var dial: some View {
        Slider(
            value: position,
            in: Double(TrackCompressor.Amount.range.lowerBound)...Double(TrackCompressor.Amount.range.upperBound)
        ) {
            editing in
            dragging = editing
            if editing { model.endDetailsEdit(track.id) }
            guard !editing, let draft else { return }
            self.draft = nil
            model.commitCompressor(TrackCompressor(amount: draft), track: track.id)
        }
        .controlSize(.small)
        .accessibilityLabel(Text(L10n.trackCompressorDial.key))
        .accessibilityValue(Text(verbatim: L10n.compressorValue(shown)))
    }

    /// A drag plays each step with no edit; a key or VoiceOver step is one edit. The slider has no
    /// `step`, which draws a tick for each value, so `Amount.dial` rounds the position.
    private var position: Binding<Double> {
        Binding(
            get: { Double(shown.value) },
            set: { position in
                if !dragging { model.endDetailsEdit(track.id) }
                let new = TrackCompressor(amount: .dial(position))
                let old = draft.map { TrackCompressor(amount: $0) } ?? model.studio?.session.track(track.id)?.compressor
                guard new != old else { return }
                if dragging {
                    draft = new.amount
                    model.previewCompressor(new, track: track.id)
                } else {
                    model.setCompressor(new, track: track.id)
                }
            })
    }

    private var playing: Binding<Bool> {
        Binding(
            get: { track.compressor.playedAmount != nil },
            set: { model.setCompressorPower($0, track: track.id) })
    }
}
