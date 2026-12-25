import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The EQ section (decision 0083 D7): the power switch, the preset pop-up, the curve, the low cut,
/// the three gain sliders, and the Details. A take turns the controls off.
struct EQSection: View {
    let model: SessionWindow
    let session: Session
    let track: Track
    var folds: Binding<EffectFolds>?
    /// The gain of a slider drag, in tenths of a dB: the readout and the curve follow it.
    @State private var drag: [EQBand: Int] = [:]
    /// The session EQ just before the last slider edit, for the reset of a double-click.
    @State private var before: TrackEQ?
    @State private var details = false

    /// The EQ at the time of a slider edit. A typed Details value and an agent edit are in the session
    /// before `track` has them.
    private var sessionEQ: TrackEQ { model.studio?.session.track(track.id)?.eq ?? track.eq }

    var body: some View {
        let enabled = model.canChangeEQ(track.id)
        VStack(alignment: .leading, spacing: 8) {
            header(enabled: enabled)
            if folds?.wrappedValue.isFolded(.eq) != true {
                VStack(alignment: .leading, spacing: 8) {
                    EQCurveView(curve: EQCurve(track: drawn, sampleRate: session.sampleRate))
                    Toggle(isOn: highPass) { Text(L10n.trackEQHighPass.key) }.toggleStyle(.checkbox)
                    VStack(spacing: 4) {
                        ForEach(EQBand.allCases, id: \.self) { band in gainRow(band) }
                    }
                    DisclosureGroup(isExpanded: $details) {
                        EQDetails(model: model, track: track)
                    } label: {
                        Text(L10n.episodeDetails.key).accessibilityLabel(Text(L10n.trackEQDetailsLabel.key))
                    }
                }
                .effectText(plays: track.eq.plays)
                .disabled(!enabled)
            }
        }
    }

    /// The track with the drag value, for the curve.
    private var drawn: Track {
        guard !drag.isEmpty else { return track }
        let eq = drag.reduce(track.eq) { $0.sliding(to: $1.value, of: $1.key) }
        var copy = session
        try? copy.setEQ([track.id: eq])
        return copy.track(track.id) ?? track
    }

    private func header(enabled: Bool) -> some View {
        EffectHead(effect: .eq, power: playing, folds: folds, enabled: enabled) {
            Picker(selection: preset) {
                ForEach(TrackEQ.Preset.allCases, id: \.self) { item in
                    Text(verbatim: L10n.eqPreset(item)).tag(TrackEQ.Preset?.some(item))
                }
                if track.eq.preset == nil { Text(L10n.trackEQPresetCustom.key).tag(TrackEQ.Preset?.none) }
            } label: {
                Text(L10n.trackEQPreset.key)
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func gainRow(_ band: EQBand) -> some View {
        let name = L10n.eqBand(band)
        return EffectRow(
            title: name,
            slider: EffectSlider(
                scale: .eqGain, value: track.eq.gain(of: band).tenths, used: track.eq != .flat, plays: track.eq.plays,
                label: L10n.eqLabel(.trackEQGainLabel, name), text: { L10n.eqGain(.slider(Double($0) / 10)) },
                edits: edits(band), drag: Binding(get: { drag[band] }, set: { drag[band] = $0 })))
    }

    /// Each edit ends the Details edit first (`endDetailsEdit`).
    private func edits(_ band: EQBand) -> EffectSliderEdits {
        EffectSliderEdits(
            preview: { tenths in
                model.endDetailsEdit(track.id)
                model.previewEQ(sessionEQ.sliding(to: tenths, of: band), track: track.id)
            },
            commit: { tenths in
                model.endDetailsEdit(track.id)
                let old = sessionEQ
                before = old
                guard model.commitEQ(old.sliding(to: tenths, of: band), track: track.id) else { return nil }
                return model.studio?.sessionRevision
            },
            reset: { model.resetEQGain(of: band, track: track.id, joining: $0, before: before) })
    }

    private var playing: Binding<Bool> {
        Binding(
            get: { track.eq.plays },
            set: { model.setEQPower($0, track: track.id) })
    }

    private var highPass: Binding<Bool> {
        Binding(get: { track.eq.highPass != nil }, set: { model.setHighPass($0, track: track.id) })
    }

    private var preset: Binding<TrackEQ.Preset?> {
        Binding(
            get: { track.eq.preset },
            set: { choice in
                guard let choice else { return }
                model.applyEQPreset(choice, track: track.id)
                if let folds { folds.wrappedValue.powered(.eq, on: true) }
            })
    }
}
