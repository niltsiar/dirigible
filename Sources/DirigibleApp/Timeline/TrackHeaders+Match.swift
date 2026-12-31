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
/// switch, the menu of Track > Match Voice for this track, what the stored curve does at the
/// amount, and the Amount slider. With no match, the section is one row with the menu. A take turns
/// the controls off.
struct MatchSection: View {
    let model: SessionWindow
    let track: Track
    var folds: Binding<EffectFolds>?
    /// The value of a drag of the Amount: the readout follows it before the release edit.
    @State private var drag: Int?
    /// The match just before the last release, for the reset of a double-click.
    @State private var before: VoiceMatch?

    var body: some View {
        if let match = track.match {
            matched(match)
        } else {
            unmatched
        }
    }

    /// The text under the name of a track with no match: what the effect does and, with no voice
    /// reference, the next step. During a voice read it says so.
    static func line(hasReference: Bool, learning: Bool, text: (L10n) -> String = { $0.text }) -> String {
        if learning { return text(.trackMatchValueLearning) }
        let purpose = text(TrackEffect.match.purpose)
        return hasReference ? purpose : purpose + ". " + text(.trackMatchReferenceHelp)
    }

    private var unmatched: some View {
        let line = Self.line(
            hasReference: model.activeVoiceReference != nil, learning: model.matchingTracks.contains(track.id))
        return EffectHead(effect: .match, power: nil, line: line) {
            Menu {
                items
            } label: {
                Text(L10n.trackFXMatchMenuNone.key)
            }
            .fixedSize()
            .accessibilityLabel(Text(TrackEffect.match.title.key))
        }
    }

    private func matched(_ match: VoiceMatch) -> some View {
        let enabled = model.canChangeEffects(track.id)
        return VStack(alignment: .leading, spacing: 8) {
            EffectHead(effect: .match, power: playing(match), folds: folds, enabled: enabled) {
                Menu {
                    items
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text(TrackEffect.match.title.key))
                // Also on in an archived session: an item that edits gives the alert with Unarchive.
                .disabled(!model.canEdit)
            }
            if folds?.wrappedValue.isFolded(.match) != true {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: match.title()).lineLimit(2).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    EffectRow(title: L10n.trackMatchAmount.text, slider: amount(match))
                }
                .effectText(plays: !match.isBypassed)
                .disabled(!enabled)
            }
        }
    }

    var items: MatchItems { MatchItems(model: model, tracks: { [track.id] }, home: track.id) }

    private func amount(_ match: VoiceMatch) -> EffectSlider {
        EffectSlider(
            scale: .matchAmount, value: match.amount.percent, used: true, plays: !match.isBypassed,
            label: L10n.trackMatchAmount.text, text: { VoiceMatch.Amount.text($0) },
            edits: EffectSliderEdits(
                preview: { percent in
                    model.endDetailsEdit(track.id)
                    model.previewMatchAmount(percent, track: track.id)
                },
                commit: { percent in
                    model.endDetailsEdit(track.id)
                    before = model.studio?.session.track(track.id)?.match
                    guard model.commitMatchAmount(percent, track: track.id) else { return nil }
                    return model.studio?.sessionRevision
                },
                reset: { model.resetMatchAmount(track.id, joining: $0, before: before) }),
            drag: $drag)
    }

    private func playing(_ match: VoiceMatch) -> Binding<Bool> {
        Binding(get: { !match.isBypassed }, set: { model.setMatchBypassed(!$0, tracks: [track.id]) })
    }
}

/// Track > Match Voice, the same submenu of the header menu, and the menu of the Match section:
/// the reference, the match, the bypass, and Remove. Each item is off when it cannot act.
struct MatchItems: View {
    let model: SessionWindow
    /// The tracks that the items act on. This body calls it, so a range drag runs no row body.
    let tracks: @MainActor () -> [TrackID]
    /// The track of the popover, whose menu takes a voice reference only from a clip of it. The header menu
    /// needs none: it selects its header first (`showHeaderMenu`), so no clip of another track is selected.
    var home: TrackID?

    var body: some View {
        let tracks = self.tracks()
        Button(L10n.menuTrackMatchReference.key) { model.run(.useAsVoiceReference) }
            .disabled(!model.canUseAsVoiceReference(on: home))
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
