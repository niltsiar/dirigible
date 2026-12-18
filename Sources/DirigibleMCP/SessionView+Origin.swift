import DirigibleCore

extension SessionView {
    /// The origin of a rendered file (decision 0057): the direct source, the source frame of its
    /// first frame, the gain that the render added to its clips, and the effects as rendered.
    struct OriginView: Encodable {
        struct EffectView: Encodable {
            /// "declip", "debleed", "rumble", "hum", "noise", or "deess".
            let kind: String
            /// The mains frequency of a hum, the corner of a rumble or a de-ess.
            var hz: Int?
            /// The reduction of a noise, the largest cut of a de-ess, the Strength of a debleed.
            var decibels: Int?
            /// The candidate level of a de-clip, in percent of the channel peak.
            var percent: Int?
            /// The reference track ID of a debleed.
            var track: String?
            /// The reference take file IDs of a debleed, in take order.
            var files: [String]?
        }

        let source: String
        let offset: Int
        let addedGain: Double
        let effects: [EffectView]

        init(_ origin: RenderOrigin) {
            source = origin.source.rawValue
            offset = origin.offset.count
            addedGain = origin.addedGain.dB
            effects = origin.treatment.effects.map { effect in
                switch effect {
                case .declip(let declip): EffectView(kind: "declip", percent: declip.percent)
                case .debleed(let debleed):
                    EffectView(
                        kind: "debleed", decibels: debleed.decibels, track: debleed.reference.rawValue,
                        files: debleed.files.map(\.rawValue))
                case .rumble(let rumble): EffectView(kind: "rumble", hz: rumble.hertz)
                case .hum(let hertz): EffectView(kind: "hum", hz: hertz.rawValue)
                case .noise(let reduction): EffectView(kind: "noise", decibels: reduction.decibels)
                case .deess(let deess): EffectView(kind: "deess", hz: deess.hertz, decibels: deess.decibels)
                }
            }
        }
    }
}

extension SessionView {
    /// The drift link of a drift-corrected file (decision 0077): the source, the source frame of its
    /// first frame, the source frames for each file frame, and the gain that the fix added.
    struct DriftView: Encodable {
        let source: String
        let offset: Int
        let ratio: Double
        let gain: Double

        init(_ drift: DriftOrigin) {
            source = drift.source.rawValue
            offset = drift.offset.count
            ratio = drift.ratio.value
            gain = drift.addedGain.dB
        }
    }
}

/// The origin of `file` in the `info` text, or an empty text for a file with no origin.
func originText(of file: AudioFile) -> String {
    guard let origin = file.origin else { return "" }
    let effects = origin.treatment.effects.map { effect in
        switch effect {
        case .declip(let declip): "declip \(declip.percent) %"
        case .debleed(let debleed):
            "debleed \(debleed.decibels) dB reference \(debleed.reference) files "
                + debleed.files.map(\.rawValue).joined(separator: ", ")
        case .rumble(let rumble): "rumble \(rumble.hertz) Hz"
        case .hum(let hertz): "hum \(hertz.rawValue) Hz"
        case .noise(let reduction): "noise \(reduction.decibels) dB"
        case .deess(let deess): "deess \(deess.decibels) dB at \(deess.hertz) Hz"
        }
    }
    return " origin \(origin.source) offset \(origin.offset) added gain \(origin.addedGain) "
        + effects.joined(separator: ", ")
}

/// The drift link of `file` in the `info` text, or an empty text for a file with no drift link.
func driftText(of file: AudioFile) -> String {
    guard let drift = file.drift else { return "" }
    return " drift \(drift.source) offset \(drift.offset) ratio \(drift.ratio.value) added gain \(drift.addedGain)"
}
