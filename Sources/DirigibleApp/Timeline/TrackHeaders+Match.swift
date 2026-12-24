import DirigibleCore
import SwiftUI

extension VoiceMatch.Amount {
    /// "75%", in the number format of the locale.
    static func text(_ percent: Int) -> String { percent.formatted(.percent) }
}

/// The state of the match of a track, for the tooltip of the `FX` button (decisions 0074 and 0083).
/// A track with no match and no read has none.
enum MatchMarkState: Equatable {
    case learning
    case matched(VoiceMatch.Amount)
    case bypassed

    init?(_ match: VoiceMatch?, learning: Bool) {
        if learning {
            self = .learning
        } else if let match {
            self = match.isBypassed ? .bypassed : .matched(match.amount)
        } else {
            return nil
        }
    }

    /// The accessibility value of the mark. `text` gives the value of a key, so a test can read a table.
    func value(text: (L10n) -> String = { $0.text }) -> String {
        switch self {
        case .learning: text(.trackMatchValueLearning)
        case .bypassed: text(.trackMatchValueOff)
        case .matched(let amount): String(format: text(.trackMatchValueOn), VoiceMatch.Amount.text(amount.percent))
        }
    }

    /// The tooltip of the mark: "Voice matched to Host, 75%".
    func help(reference: String, text: (L10n) -> String = { $0.text }) -> String {
        switch self {
        case .learning: value(text: text)
        case .bypassed: String(format: text(.trackMatchHelpOff), reference)
        case .matched(let amount):
            String(format: text(.trackMatchHelpOn), reference, VoiceMatch.Amount.text(amount.percent))
        }
    }
}

extension VoiceMatch {
    /// The first line of the popover: the stored reference name, and the largest boost and cut of
    /// the stored curve at the amount, to 0.1 dB.
    func title(locale: Locale = .current, text: (L10n) -> String = { $0.text }) -> String {
        let (boost, cut) = extremes(at: amount)
        return String(
            format: text(.trackMatchTitle), reference, L10n.matchDecibels(boost, locale: locale, text: text),
            L10n.matchDecibels(cut, locale: locale, text: text))
    }
}

/// The Match section of the effects popover (decisions 0074 D8 and 0083 D7): the power
/// switch, what the stored curve does at the amount, the Amount slider, and Remove. With no match,
/// one line says so. A take turns the controls off.
struct MatchSection: View {
    let model: SessionWindow
    let track: Track
    /// The value of a drag of the Amount: the readout follows it before the release edit.
    @State private var drag: Int?

    var body: some View {
        if let match = track.match {
            matched(match).disabled(!model.canEdit)
        } else {
            Text(L10n.trackFXMatchNone.key).foregroundStyle(Color(nsColor: .popoverQuietText))
        }
    }

    private func matched(_ match: VoiceMatch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            EffectHead(name: .menuTrackMatch, isOn: playing(match))
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: match.title()).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                EffectRow(title: L10n.trackMatchAmount.text, slider: amount(match))
            }
            .effectText(plays: !match.isBypassed)
            HStack {
                Spacer()
                Button(L10n.trackMatchRemove.key) { model.removeMatch(tracks: [track.id]) }
            }
        }
    }

    /// A move of the Amount keeps the bypass, in the preview and in the edit. An edit ends the Details
    /// edit of the EQ first (`endDetailsEdit`).
    private func amount(_ match: VoiceMatch) -> EffectSlider {
        EffectSlider(
            scale: .matchAmount, value: match.amount.percent, used: true, plays: !match.isBypassed, moveTurnsOn: false,
            label: L10n.trackMatchAmount.text, text: { VoiceMatch.Amount.text($0) },
            edits: EffectSliderEdits(
                preview: { model.previewMatchAmount($0, track: track.id) },
                commit: { percent in
                    model.endDetailsEdit(track.id)
                    guard model.commitMatchAmount(percent, track: track.id) else { return nil }
                    return model.studio?.sessionRevision
                },
                reset: { model.resetMatchAmount(track.id, joining: $0) }),
            drag: $drag)
    }

    private func playing(_ match: VoiceMatch) -> Binding<Bool> {
        Binding(get: { !match.isBypassed }, set: { model.setMatchBypassed(!$0, tracks: [track.id]) })
    }
}

/// Track > Match Voice and the same submenu of the header menu: the reference, the match, the
/// bypass, and Remove. Each item is off when it cannot act.
struct MatchItems: View {
    let model: SessionWindow
    /// The row of the header menu; nil for Track > Match Voice.
    let headerRow: TrackID?

    var body: some View {
        let tracks = headerRow.map(model.headerMenuTracks) ?? model.roleMenuTracks
        Button(L10n.menuTrackMatchReference.key) { model.run(.useAsVoiceReference) }
            .disabled(!model.isOn(.useAsVoiceReference))
        if let reference = model.activeVoiceReference {
            Button(L10n.menuTrackMatchTo.format(reference.name)) { Task { await model.matchVoice(tracks: tracks) } }
                .disabled(!model.canMatchVoice(tracks: tracks))
        } else {
            Button(L10n.menuTrackMatchToNone.key) {}.disabled(true).help(Text(L10n.trackMatchReferenceHelp.key))
        }
        Divider()
        Toggle(
            L10n.trackMatchBypass.key,
            isOn: Binding(get: { model.matchBypassed(tracks) }, set: { model.setMatchBypassed($0, tracks: tracks) })
        ).disabled(!model.canChangeMatch(tracks: tracks))
        Button(L10n.trackMatchRemove.key) { model.removeMatch(tracks: tracks) }
            .disabled(!model.canChangeMatch(tracks: tracks))
    }
}

extension SessionWindow {
    /// True when there is a match among `tracks` and each match is bypassed.
    func matchBypassed(_ tracks: [TrackID]) -> Bool {
        let matches = tracks.compactMap { studio?.session.track($0)?.match }
        return !matches.isEmpty && matches.allSatisfy(\.isBypassed)
    }
}
