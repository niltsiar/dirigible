import DirigibleCore

/// The one rule for a de-ess at a session rate (decisions 0064 D9 and 0086): a frequency over
/// `cornerLimit(rate:)` makes no de-ess stage, so the mix plays the track with no de-ess.
extension DeEss {
    /// True when the session rate `sampleRate` takes the frequency.
    package func fits(sampleRate: Int) -> Bool { hertz <= cornerLimit(rate: sampleRate) }

    /// The highest frequency that the rate takes: the smaller of 16,000 Hz and the corner limit of
    /// the rate. Nil when the rate takes no value of the range.
    package static func hertzTop(sampleRate: Int) -> Int? {
        let limit = cornerLimit(rate: sampleRate)
        return limit >= hertzRange.lowerBound ? min(hertzRange.upperBound, limit) : nil
    }
}

extension TrackDeEss {
    /// True when the de-ess is on, not bypassed, and over the limit of the rate: it shows a value
    /// that plays nothing. A store keeps such a value (an import from a higher rate).
    package func isInactive(sampleRate: Int) -> Bool { played.map { !$0.fits(sampleRate: sampleRate) } ?? false }

    /// True when the mix plays the de-ess at the rate.
    package func plays(sampleRate: Int) -> Bool { played?.fits(sampleRate: sampleRate) ?? false }

    /// The de-ess after a slider moves `hertz` or `decibels`: the other value stays, the de-ess plays
    /// (a bypassed one plays again), and the frequency stays under `top`, so an inactive de-ess
    /// plays again. An off de-ess starts from `DeEss.standard`. Nil when a value is outside its range.
    package func moved(hertz: Int? = nil, decibels: Int? = nil, top: Int) -> TrackDeEss? {
        let base = value ?? .standard
        guard let moved = DeEss(hertz: min(hertz ?? base.hertz, top), decibels: decibels ?? base.decibels) else {
            return nil
        }
        return TrackDeEss(moved)
    }
}
