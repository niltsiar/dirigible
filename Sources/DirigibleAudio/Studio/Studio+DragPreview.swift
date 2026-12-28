import DirigibleCore
import Foundation

/// A change of the sound of one track that a drag plays before its edit: the fader (F94), the pan
/// dial (decision 0085 D8), the match Amount (0074), and the controls of the EQ (0083), the de-ess
/// (0086), the noise gate (0088), and the compressor (0084).
public enum TrackSoundChange: Hashable, Sendable {
    case gain(Gain)
    case pan(TrackPan)
    case matchAmount(VoiceMatch.Amount)
    case eq(TrackEQ)
    case deess(TrackDeEss)
    case noiseGate(TrackNoiseGate)
    case compressor(TrackCompressor)

    /// Another match amount also turns off the bypass of the match. An amount equal to the one of
    /// `session` changes nothing.
    package func apply(to session: inout Session, track: TrackID) throws(SessionError) {
        switch self {
        case .gain(let gain): try session.setGain(gain, track: track)
        case .pan(let pan): try session.setPan(pan, track: track)
        case .matchAmount(let amount):
            let moves = session.track(track)?.match?.amount != amount
            try session.setMatchAmount(amount, tracks: [track])
            if moves { try session.setMatchBypassed(false, tracks: [track]) }
        case .eq(let eq): try session.setEQ([track: eq])
        case .deess(let deess): try session.setDeEss([track: deess])
        case .noiseGate(let gate): try session.setNoiseGate([track: gate])
        case .compressor(let compressor): try session.setCompressor([track: compressor])
        }
    }
}

extension Studio {
    /// Plays `change` on `track` during play and in the record monitor, with no edit and no autosave:
    /// a drag step. The mouse-up makes the one edit, then `endPreview` ends the preview. Stopped, it
    /// reaches the monitor only, and a play that starts before `endPreview` has it. The gain and the
    /// pan act when `canChangeMix` is true, also during a take; during a take each other change throws
    /// `busy`. A match amount on a track with no match throws `noMatch`.
    public func preview(_ change: TrackSoundChange, track: TrackID) throws(StudioError) {
        switch change {
        case .gain, .pan: try checkMixChange()
        case .matchAmount, .eq, .deess, .noiseGate, .compressor: try checkIdle()
        }
        var checked = session
        do { try change.apply(to: &checked, track: track) } catch { throw .session(error) }
        play.preview = (track, change)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Ends the preview of a drag. When the session differs from what the preview played, it sends the
    /// session again. After the edit of a mouse-up the Player has the session already.
    public func endPreview() {
        guard play.preview != nil else { return }
        let differed = previewedSession() != session
        play.preview = nil
        if differed { sendSession() }
    }
}
