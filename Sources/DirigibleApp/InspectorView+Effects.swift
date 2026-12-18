import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI

extension InspectorView {
    /// The read-only Effects row (decision 0057, C10): the label, then the effects of the clips.
    /// Clips with no render have no row.
    @ViewBuilder func effectsRow(_ inspection: ClipInspection) -> some View {
        if let effects = Self.effectsText(inspection.clips, in: studio.session) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.inspectorEffects.key)
                Text(verbatim: effects).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The effects of the render chain of each clip, the first render first, for example "Reduce
    /// Noise 12 dB". Mixed when two clips show other texts, also a render and a plain clip; nil when
    /// no clip is on a rendered file. A debleed shows only its Strength (decision 0087 D7), so its
    /// reference track and files never make the text Mixed.
    static func effectsText(
        _ clips: [ClipID], in session: Session, text: (L10n) -> String = { $0.text }
    ) -> String? {
        let files = Dictionary(
            session.tracks.flatMap(\.clips).map { ($0.id, $0.file) }, uniquingKeysWith: { a, _ in a })
        let texts = clips.map { clip in
            let effects = files[clip].map { session.origins(ofFile: $0).reversed().flatMap(\.treatment.effects) } ?? []
            return effects.isEmpty ? nil : effects.map { effectText($0, text: text) }.joined(separator: ", ")
        }
        guard texts.contains(where: { $0 != nil }) else { return nil }
        guard let first = texts.first, texts.allSatisfy({ $0 == first }) else { return text(.inspectorMixed) }
        return first
    }

    private static func effectText(_ effect: Effect, text: (L10n) -> String) -> String {
        switch effect {
        case .declip(let declip): String(format: text(.inspectorEffectDeclip), locale: .current, declip.percent)
        case .debleed(let debleed):
            String(format: text(.inspectorEffectDebleed), locale: .current, debleed.decibels)
        case .rumble(let rumble): String(format: text(.inspectorEffectRumble), locale: .current, rumble.hertz)
        case .hum(let hum): String(format: text(.inspectorEffectHum), locale: .current, hum.rawValue)
        case .noise(let noise): String(format: text(.inspectorEffectNoise), locale: .current, noise.decibels)
        case .deess(let deess):
            String(format: text(.inspectorEffectDeess), locale: .current, deess.decibels, deess.hertz)
        }
    }
}
