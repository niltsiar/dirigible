import DirigibleCore

/// A change of the track mix (decision 0039): the one kind of edit that the app can make while a
/// take records. It changes only the gain, the mute flag, or the solo flag of tracks.
public enum TrackMixChange: Hashable, Sendable {
    /// Each track gets its own gain: Raise, Lower, and Reset Track Volume, and a fader commit.
    case gains([TrackID: Gain])
    case muted(Bool, tracks: [TrackID])
    case soloed(Bool, tracks: [TrackID])
}

extension Studio {
    /// True when the studio is idle, or while a take records and no settle runs: the one rule of
    /// M, S, the fader, and the Track volume items.
    public var canChangeMix: Bool { canAddTakeMarker || (isIdle && !settling) }

    /// Applies `change` as one undo entry with one autosave, as `edit` does. While a take records,
    /// the entry goes before the entry of the take (decision 0018 **Markers**), and the monitor
    /// and the take mix of a pre-roll take follow it. Throws `.busy` when `canChangeMix` is false,
    /// and `.archived` on an idle archived studio. An unknown track throws and changes nothing.
    public func changeMix(_ change: TrackMixChange) throws(StudioError) {
        try checkMixChange()
        do throws(SessionError) {
            try recordEdit(agent: nil) { session throws(SessionError) in
                switch change {
                case .gains(let gains): for (track, gain) in gains { try session.setGain(gain, track: track) }
                case .muted(let on, let tracks): try session.setMuted(on, tracks: tracks)
                case .soloed(let on, let tracks): try session.setSoloed(on, tracks: tracks)
                }
            }
        } catch { throw .session(error) }
    }

    /// The refusals of `changeMix` and of a fader drag step.
    func checkMixChange() throws(StudioError) {
        if !canAddTakeMarker { try checkIdle() }
    }
}
