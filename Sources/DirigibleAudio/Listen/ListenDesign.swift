import DirigibleCore

/// The stages of one listened track that the design queue of a `Listener` designs: the band gains
/// of its match, its EQ (decision 0083 D5), the amount of its compressor (decision 0084 D5), its
/// de-ess (decision 0086), and its noise gate (decision 0088).
struct ListenStages: Hashable, Sendable {
    let match: ThirdOctave.Gains?
    let eq: TrackEQ?
    let compressor: TrackCompressor.Amount?
    let deess: DeEss?
    let noiseGate: NoiseGate?

    /// True when the track has a stage to design.
    var plays: Bool { match != nil || eq != nil || compressor != nil || deess != nil || noiseGate != nil }
}

extension ListenTrack {
    var stages: ListenStages {
        ListenStages(match: match, eq: eq, compressor: compressor, deess: deess, noiseGate: noiseGate)
    }
}

extension Listener {
    /// The designs of the stages of one track at one rate: the match cascade, the EQ sections, the
    /// detector parameters with the compressor and noise gate parts, and the de-ess parameters. A
    /// rate over `ListenMix.detectorRateLimit` gives no detector and no de-ess, and a de-ess corner
    /// over `cornerLimit(rate:)` of the rate gives no de-ess.
    struct Design: Sendable {
        let stages: ListenStages
        let rate: Double
        let cascade: MatchCascade?
        let sections: EQSections?
        let detector: CompressorDetector.Parameters?
        let deesser: DeEssDetector.Parameters?

        init(_ stages: ListenStages, rate: Double, designMatch: (ThirdOctave.Gains, Double) -> MatchCascade) {
            self.stages = stages
            self.rate = rate
            cascade = stages.match.map { designMatch($0, rate) }
            sections = stages.eq.map { EQSections($0, sampleRate: Int(rate)) }
            let limited = rate > Double(ListenMix.detectorRateLimit)
            detector =
                limited
                ? nil
                : CompressorDetector.Parameters(
                    curve: stages.compressor?.curve,
                    noiseGate: stages.noiseGate.map { (Double($0.threshold), Double($0.range)) }, sampleRate: Int(rate))
            deesser =
                limited
                ? nil
                : stages.deess.flatMap {
                    DeEssDetector.Parameters(hertz: $0.hertz, decibels: $0.decibels, sampleRate: Int(rate))
                }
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

        /// The match cascade, the EQ sections, the detector parameters, and the de-ess parameters
        /// of each track with stages: its design at `rate`, the design of older stages while the new
        /// one waits. A track with no design at `rate` plays dry.
        func designed() -> (
            cascades: [TrackID: MatchCascade], eqs: [TrackID: EQSections],
            compressors: [TrackID: CompressorDetector.Parameters], deesses: [TrackID: DeEssDetector.Parameters]
        ) {
            var cascades: [TrackID: MatchCascade] = [:]
            var eqs: [TrackID: EQSections] = [:]
            var compressors: [TrackID: CompressorDetector.Parameters] = [:]
            var deesses: [TrackID: DeEssDetector.Parameters] = [:]
            for track in tracks where track.stages.plays {
                guard let design = designs[track.id], design.rate == rate else { continue }
                cascades[track.id] = design.cascade
                eqs[track.id] = design.sections
                compressors[track.id] = design.detector
                deesses[track.id] = design.deesser
            }
            return (cascades, eqs, compressors, deesses)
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
            let (cascades, eqs, compressors, deesses) = designed()
            ring?.setMix(tracks, cascades: cascades, eqs: eqs, compressors: compressors, deesses: deesses)
        }
    }
}
