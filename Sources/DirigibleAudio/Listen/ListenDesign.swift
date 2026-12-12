import DirigibleCore

/// The stages of one listened track that the design queue of a `Listener` designs: the band gains
/// of its match and its EQ (decision 0083 D5).
struct ListenStages: Hashable, Sendable {
    let match: ThirdOctave.Gains?
    let eq: TrackEQ?

    /// True when the track has a stage to design.
    var plays: Bool { match != nil || eq != nil }
}

extension ListenTrack {
    var stages: ListenStages { ListenStages(match: match, eq: eq) }
}

extension Listener {
    /// The designs of the stages of one track at one rate: the match cascade and the EQ sections.
    struct Design: Sendable {
        let stages: ListenStages
        let rate: Double
        let cascade: MatchCascade?
        let sections: EQSections?

        init(_ stages: ListenStages, rate: Double, designMatch: (ThirdOctave.Gains, Double) -> MatchCascade) {
            self.stages = stages
            self.rate = rate
            cascade = stages.match.map { designMatch($0, rate) }
            sections = stages.eq.map { EQSections($0, sampleRate: Int(rate)) }
        }
    }

    /// The state that `mute` and `setMix` change from any thread: the mix, the mute, the ring of
    /// the current appearance, the rate of that ring, and the last design of each track. A new ring
    /// takes the mix and the mute.
    struct Shared {
        var tracks: [ListenTrack]
        var muted = false
        var ring: ListenRing?
        var rate: Double?
        var designs: [TrackID: Design] = [:]

        /// The match cascade and the EQ sections of each track with stages: its design at `rate`,
        /// the design of older stages while the new one waits. A track with no design at `rate`
        /// plays dry.
        func designed() -> (cascades: [TrackID: MatchCascade], eqs: [TrackID: EQSections]) {
            var cascades: [TrackID: MatchCascade] = [:]
            var eqs: [TrackID: EQSections] = [:]
            for track in tracks where track.stages.plays {
                guard let design = designs[track.id], design.rate == rate else { continue }
                cascades[track.id] = design.cascade
                eqs[track.id] = design.sections
            }
            return (cascades, eqs)
        }

        /// The stages of each track with stages and no design of them at `rate`.
        func waiting(at rate: Double) -> [(TrackID, ListenStages)] {
            tracks.compactMap { track in
                guard track.stages.plays else { return nil }
                let design = designs[track.id]
                return design?.stages == track.stages && design?.rate == rate ? nil : (track.id, track.stages)
            }
        }

        func writeMix() {
            let (cascades, eqs) = designed()
            ring?.setMix(tracks, cascades: cascades, eqs: eqs)
        }
    }
}
