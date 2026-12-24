import DirigibleAudio
import DirigibleCore

/// The effects of a track, in signal order (decision 0083 D7). A used effect is one that the track
/// holds, on or bypassed.
enum TrackEffect: CaseIterable {
    case match, eq, deess, noiseGate, compressor

    static func used(on track: Track) -> Set<TrackEffect> { Set(allCases.filter { $0.isUsed(on: track) }) }

    func isUsed(on track: Track) -> Bool {
        switch self {
        case .match: track.match != nil
        case .eq: track.eq != .flat
        case .deess: track.deess != .off
        case .noiseGate: track.noiseGate != .off
        case .compressor: track.compressor != .off
        }
    }

    /// True when the effect is heard. A de-ess over the limit of the session rate plays nothing.
    func plays(on track: Track, sampleRate: Int) -> Bool {
        switch self {
        case .match: track.match?.plays == true
        case .eq: track.eq.plays
        case .deess: track.deess.plays(sampleRate: sampleRate)
        case .noiseGate: track.noiseGate.played != nil
        case .compressor: track.compressor.playedAmount != nil
        }
    }

    var title: L10n {
        switch self {
        case .match: .menuTrackMatch
        case .eq: .trackEQTitle
        case .deess: .trackDeEssTitle
        case .noiseGate: .trackGateTitle
        case .compressor: .trackCompressorTitle
        }
    }

    /// What the effect does, in one line.
    var purpose: L10n {
        switch self {
        case .match: .trackFXMatchLine
        case .eq: .trackEQLine
        case .deess: .trackFXDeEssLine
        case .noiseGate: .trackFXGateLine
        case .compressor: .trackFXCompressorLine
        }
    }
}

/// The folded sections of the effects popover. A folded section shows its first row only. A fold is
/// no edit, and no session holds it.
struct EffectFolds: Equatable {
    private(set) var folded: Set<TrackEffect>

    /// The folds at the open of the popover: each unused effect.
    init(used: Set<TrackEffect>) { folded = Set(TrackEffect.allCases).subtracting(used) }

    func isFolded(_ effect: TrackEffect) -> Bool { folded.contains(effect) }

    /// An effect that becomes used unfolds. No change of the session folds a section.
    mutating func sessionChanged(from old: Set<TrackEffect>, to new: Set<TrackEffect>) {
        folded.subtract(new.subtracting(old))
    }

    /// Power on unfolds, also for an effect that was bypassed. Power off folds nothing.
    mutating func powered(_ effect: TrackEffect, on: Bool) {
        if on { folded.remove(effect) }
    }

    mutating func toggle(_ effect: TrackEffect) { folded.formSymmetricDifference([effect]) }
}
