import DirigibleCore

/// A change of the track mix (decision 0039): one of the two kinds of edit that the app can make
/// while a take records, with a take marker (decision 0018 **Markers**). It changes only the gain,
/// the mute flag, the solo flag, or the pan of tracks.
public enum TrackMixChange: Hashable, Sendable {
    /// Each track gets its own gain: Raise, Lower, and Reset Track Volume, and a fader commit.
    case gains([TrackID: Gain])
    case muted(Bool, tracks: [TrackID])
    case soloed(Bool, tracks: [TrackID])
    /// Each track gets its own pan: a dial commit, reset, or step (decision 0085 D8).
    case pans([TrackID: TrackPan])

    func apply(to session: inout Session) throws(SessionError) {
        switch self {
        case .gains(let gains): for (track, gain) in gains { try session.setGain(gain, track: track) }
        case .muted(let on, let tracks): try session.setMuted(on, tracks: tracks)
        case .soloed(let on, let tracks): try session.setSoloed(on, tracks: tracks)
        case .pans(let pans): for (track, pan) in pans { try session.setPan(pan, track: track) }
        }
    }
}

extension Studio {
    /// True when the studio is idle, or while a take records and no settle runs: the one rule of
    /// M, S, the fader, and the Track volume items.
    public var canChangeMix: Bool { canAddTakeMarker || (isIdle && !settling) }

    /// Applies `change` as one undo entry with one autosave, as `edit` does. While a take records,
    /// the entry goes before the entry of the take (decision 0018 **Markers**), and the monitor
    /// and the take mix of a pre-roll take follow it. Throws `.busy` when `canChangeMix` is false,
    /// and `.archived` on an idle archived studio. An unknown track throws and changes nothing.
    /// When `revision` is the current `sessionRevision`, the change joins the last undo entry
    /// (`amend`): the reset of a fader double-click joins the edit of its first click.
    public func changeMix(_ change: TrackMixChange, joining revision: Int? = nil) throws(StudioError) {
        try checkMixChange()
        do throws(SessionError) {
            if revision == sessionRevision {
                try amendEntry { session throws(SessionError) in try change.apply(to: &session) }
            } else {
                try recordEdit(agent: nil) { session throws(SessionError) in try change.apply(to: &session) }
            }
        } catch { throw .session(error) }
    }

    /// The refusals of `changeMix` and of a fader drag step.
    func checkMixChange() throws(StudioError) {
        if !canAddTakeMarker { try checkIdle() }
    }
}
