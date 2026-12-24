import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The De-ess section (decision 0086): the power switch, the Amount slider (the largest cut, 1 to
/// 40 dB), and the Reduction meter under it. The Details hold the Frequency slider. A take turns the
/// controls off, and so does a session rate that takes no de-ess frequency.
struct DeEssSection: View {
    let model: SessionWindow
    let track: Track
    let sampleRate: Int
    /// The value of a slider drag: the readout follows it before the release edit.
    @State private var amountDrag: Int?
    @State private var frequencyDrag: Int?
    /// The session de-ess just before the last slider edit, for the reset of a double-click.
    @State private var before: TrackDeEss?
    @State var details = false

    private var top: Int? { DeEss.hertzTop(sampleRate: sampleRate) }

    /// The top of the Frequency slider: the top of the stage when it is over the lowest frequency,
    /// else none. A slider of one value has nothing to move, so the Details are not shown.
    static func frequencyTop(sampleRate: Int) -> Int? {
        DeEss.hertzTop(sampleRate: sampleRate).flatMap { $0 > DeEss.hertzRange.lowerBound ? $0 : nil }
    }

    /// The de-ess at the time of a slider edit. An agent edit is in the session before `track` has it.
    private var sessionDeEss: TrackDeEss { model.studio?.session.track(track.id)?.deess ?? track.deess }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: playing) { Text(L10n.trackDeEssTitle.key) }
                    .toggleStyle(PowerToggleStyle())
                Text(L10n.trackDeEssTitle.key).font(.headline)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                EffectRow(title: L10n.trackDeEssAmount.text, slider: amount)
                ReductionRow(model: model, track: track.id, source: .deess)
                if track.deess.isInactive(sampleRate: sampleRate) {
                    Text(L10n.trackDeEssOverLimit.key).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let sliderTop = Self.frequencyTop(sampleRate: sampleRate) {
                    DisclosureGroup(isExpanded: $details) {
                    } label: {
                        Text(L10n.episodeDetails.key)
                    }
                    .accessibilityLabel(Text(L10n.trackDeEssDetailsLabel.key))
                    if details {
                        EffectRow(title: L10n.trackDeEssFrequency.text, slider: frequency(.frequency(top: sliderTop)))
                    }
                }
            }
        }
        .disabled(!model.canChangeDeEss(track.id) || top == nil)
    }

    private var amount: EffectSlider {
        EffectSlider(
            scale: .deessAmount, value: track.deess.shown(top: top).decibels, used: track.deess != .off,
            plays: track.deess.plays(sampleRate: sampleRate), label: L10n.trackDeEssAmountLabel.text,
            text: { L10n.deessAmount($0) },
            edits: edits(
                { $0.sliding(decibels: $1, top: top) },
                reset: {
                    model.resetDeEss(
                        decibels: EffectScale.deessAmount.start, track: track.id, joining: $0, before: before)
                }),
            drag: $amountDrag)
    }

    private func frequency(_ scale: EffectScale) -> EffectSlider {
        EffectSlider(
            scale: scale, value: track.deess.shown(top: top).hertz, used: track.deess != .off,
            plays: track.deess.plays(sampleRate: sampleRate), label: L10n.trackDeEssFrequencyLabel.text,
            text: { L10n.deessFrequency($0) },
            edits: edits(
                { $0.sliding(hertz: $1, top: top) },
                reset: { model.resetDeEss(hertz: scale.start, track: track.id, joining: $0, before: before) }),
            drag: $frequencyDrag)
    }

    /// Each edit ends the Details edit of the EQ first (`endDetailsEdit`).
    private func edits(
        _ slide: @escaping (TrackDeEss, Int) -> TrackDeEss, reset: @escaping (Int?) -> Void
    ) -> EffectSliderEdits {
        EffectSliderEdits(
            preview: { value in
                model.endDetailsEdit(track.id)
                model.previewDeEss(slide(sessionDeEss, value), track: track.id)
            },
            commit: { value in
                model.endDetailsEdit(track.id)
                let old = sessionDeEss
                before = old
                guard model.commitDeEss(slide(old, value), track: track.id) else { return nil }
                return model.studio?.sessionRevision
            },
            reset: reset)
    }

    private var playing: Binding<Bool> {
        Binding(get: { track.deess.plays(sampleRate: sampleRate) }, set: { model.setDeEssPower($0, track: track.id) })
    }
}
