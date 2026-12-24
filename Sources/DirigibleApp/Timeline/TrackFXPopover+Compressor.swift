import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The Compressor section (decision 0084 D7): the power switch, one "Compression" dial with no
/// unit, and the gain-reduction meter under it. A take turns the controls off.
struct CompressorSection: View {
    let model: SessionWindow
    let track: Track
    /// The value of a dial drag: the readout follows it before the release edit.
    @State private var drag: Int?
    /// The session compressor just before the last dial edit, for the reset of a double-click.
    @State private var before: TrackCompressor?

    /// The compressor at the time of a dial edit. An agent edit is in the session before `track` has it.
    private var sessionCompressor: TrackCompressor {
        model.studio?.session.track(track.id)?.compressor ?? track.compressor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackCompressorTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackCompressorTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                EffectRow(title: L10n.trackCompressorDial.text, slider: dial)
                ReductionRow(model: model, track: track.id, source: .compressor)
            }
        }
        .disabled(!model.canChangeCompressor(track.id))
    }

    private var dial: EffectSlider {
        EffectSlider(
            scale: .compression, value: track.compressor.shown.value, used: track.compressor != .off,
            plays: track.compressor.playedAmount != nil, label: L10n.trackCompressorDial.text,
            text: { String($0) }, spokenText: { L10n.compressorValue(.dial(Double($0))) }, edits: edits, drag: $drag)
    }

    /// Each edit ends the Details edit of the EQ first (`endDetailsEdit`).
    private var edits: EffectSliderEdits {
        EffectSliderEdits(
            preview: { value in
                model.endDetailsEdit(track.id)
                model.previewCompressor(sessionCompressor.sliding(to: value), track: track.id)
            },
            commit: { value in
                model.endDetailsEdit(track.id)
                let old = sessionCompressor
                before = old
                guard model.commitCompressor(old.sliding(to: value), track: track.id) else { return nil }
                return model.studio?.sessionRevision
            },
            reset: { model.resetCompressor(track.id, joining: $0, before: before) })
    }

    private var playing: Binding<Bool> {
        Binding(
            get: { track.compressor.playedAmount != nil },
            set: { model.setCompressorPower($0, track: track.id) })
    }
}
