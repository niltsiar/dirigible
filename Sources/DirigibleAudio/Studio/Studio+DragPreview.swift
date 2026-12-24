import DirigibleCore
import Foundation

extension Studio {
    /// Plays `gain` on `track` during play, with no edit and no autosave: the drag of the track
    /// fader (F94). The mouse-up makes the one edit, then `endPreview` ends the preview. Stopped,
    /// it reaches the monitor only, and a play that starts before `endPreview` has it. It acts when
    /// `canChangeMix` is true.
    public func previewGain(_ gain: Gain, track: TrackID) throws(StudioError) {
        try checkMixChange()
        var checked = session
        do { try checked.setGain(gain, track: track) } catch { throw .session(error) }
        play.preview = (track, gain)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Plays `eq` on `track` during play and in the record monitor, with no edit and no autosave: the
    /// drag of an EQ control (decision 0083). The mouse-up makes the one edit, then `endPreview` ends
    /// the preview. Stopped, it reaches the monitor only, and a play that starts before `endPreview`
    /// has it. A take throws `busy`.
    public func previewEQ(_ eq: TrackEQ, track: TrackID) throws(StudioError) {
        try checkNotBusy()
        try checkReadable()
        var checked = session
        do { try checked.setEQ([track: eq]) } catch { throw .session(error) }
        play.eqPreview = (track, eq)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Plays `compressor` on `track` during play and in the record monitor, with no edit and no
    /// autosave: the drag of the compressor dial (decision 0084 D7). The mouse-up makes the one edit,
    /// then `endPreview` ends the preview. Stopped, it reaches the monitor only, and a play that starts
    /// before `endPreview` has it. A take throws `busy`.
    public func previewCompressor(_ compressor: TrackCompressor, track: TrackID) throws(StudioError) {
        try checkNotBusy()
        try checkReadable()
        var checked = session
        do { try checked.setCompressor([track: compressor]) } catch { throw .session(error) }
        play.compressorPreview = (track, compressor)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Plays `deess` on `track` during play and in the record monitor, with no edit and no autosave:
    /// the drag of a de-ess slider (decision 0086). The mouse-up makes the one edit, then
    /// `endPreview` ends the preview. Stopped, it reaches the monitor only, and a play that starts before
    /// `endPreview` has it. A take throws `busy`.
    public func previewDeEss(_ deess: TrackDeEss, track: TrackID) throws(StudioError) {
        try checkNotBusy()
        try checkReadable()
        var checked = session
        do { try checked.setDeEss([track: deess]) } catch { throw .session(error) }
        play.deessPreview = (track, deess)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Plays `gate` on `track` during play and in the record monitor, with no edit and no autosave:
    /// the drag of a noise gate slider (decision 0088 D9). The mouse-up makes the one edit, then
    /// `endPreview` ends the preview. Stopped, it reaches the monitor only, and a play that starts before
    /// `endPreview` has it. A take throws `busy`.
    public func previewNoiseGate(_ gate: TrackNoiseGate, track: TrackID) throws(StudioError) {
        try checkNotBusy()
        try checkReadable()
        var checked = session
        do { try checked.setNoiseGate([track: gate]) } catch { throw .session(error) }
        play.noiseGatePreview = (track, gate)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Plays `pan` on `track` during play and in the record monitor, with no edit and no autosave: the
    /// drag of the pan dial (decision 0085 D8). The mouse-up makes the one edit, then `endPreview` ends
    /// the preview. Stopped, it reaches the monitor only, and a play that starts before `endPreview` has
    /// it. It acts when `canChangeMix` is true, so a drag works during a take, as the fader drag of
    /// `previewGain` does.
    public func previewPan(_ pan: TrackPan, track: TrackID) throws(StudioError) {
        try checkMixChange()
        var checked = session
        do { try checked.setPan(pan, track: track) } catch { throw .session(error) }
        play.panPreview = (track, pan)
        if play.playback == .stopped { refreshMonitor(previewedSession()) } else { sendSession() }
    }

    /// Ends the preview of a drag of a fader, a match amount, an EQ, a de-ess, a noise gate, a
    /// compressor, or a pan. When the session value differs from the preview value, it sends the
    /// session again. After the edit of a mouse-up the Player has the session already.
    public func endPreview() {
        if let preview = play.matchPreview {
            play.matchPreview = nil
            if session.track(preview.track)?.match?.amount != preview.amount { sendSession() }
        }
        if let preview = play.eqPreview {
            play.eqPreview = nil
            if session.track(preview.track)?.eq != preview.eq { sendSession() }
        }
        if let preview = play.deessPreview {
            play.deessPreview = nil
            if session.track(preview.track)?.deess != preview.deess { sendSession() }
        }
        if let preview = play.noiseGatePreview {
            play.noiseGatePreview = nil
            if session.track(preview.track)?.noiseGate != preview.gate { sendSession() }
        }
        if let preview = play.compressorPreview {
            play.compressorPreview = nil
            if session.track(preview.track)?.compressor != preview.compressor { sendSession() }
        }
        if let preview = play.panPreview {
            play.panPreview = nil
            if session.track(preview.track)?.pan != preview.pan { sendSession() }
        }
        guard let preview = play.preview else { return }
        play.preview = nil
        if session.track(preview.track)?.gain != preview.gain { sendSession() }
    }
}
