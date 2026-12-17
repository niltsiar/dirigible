import DirigibleAudio
import DirigibleCore
import Foundation

extension DeEss {
    /// The top of the Frequency slider: the smaller of 16,000 Hz and the corner limit of the session
    /// rate, so a value of the slider plays a de-ess (decision 0086). Nil when the rate takes no
    /// value of the range.
    static func hertzTop(sampleRate: Int) -> Int? {
        let limit = cornerLimit(rate: sampleRate)
        return limit >= hertzRange.lowerBound ? min(hertzRange.upperBound, limit) : nil
    }
}

extension TrackDeEss {
    /// The de-ess after a slider moves `hertz` or `decibels`: the other value stays, the de-ess plays
    /// (a bypassed one plays again), and the frequency stays under `top`. An off de-ess starts from
    /// `DeEss.standard`. Nil when a value is outside its range.
    func moved(hertz: Int? = nil, decibels: Int? = nil, top: Int) -> TrackDeEss? {
        let base = value ?? .standard
        guard let moved = DeEss(hertz: min(hertz ?? base.hertz, top), decibels: decibels ?? base.decibels) else {
            return nil
        }
        return TrackDeEss(moved)
    }
}

/// The De-ess controls of the effects popover (decision 0086). Each change is one studio edit, as an
/// EQ edit, so a take refuses it.
extension SessionWindow {
    /// The de-ess controls act on an idle studio, as the EQ controls: a take turns them off.
    func canChangeDeEss(_ track: TrackID) -> Bool { idleStudio?.session.track(track) != nil }

    /// One edit. A value equal to the session de-ess makes no edit. Returns true for an edit.
    @discardableResult func setDeEss(_ deess: TrackDeEss, track: TrackID) -> Bool {
        guard let old = idleStudio?.session.track(track)?.deess, old != deess else { return false }
        return edit(ripple: false) { session throws(SessionError) in
            try session.setDeEss([track: deess])
        } != nil
    }

    /// A slider drag step: the Player and the record monitor play `deess` with no edit and no
    /// autosave. With no play, only the monitor plays it. During a take the studio refuses it.
    func previewDeEss(_ deess: TrackDeEss, track: TrackID) {
        try? studio?.previewDeEss(deess, track: track)
    }

    /// The slider release: one edit with `deess`, then the end of the preview, so a later edit or an
    /// undo plays the session value. Returns true for an edit.
    @discardableResult func commitDeEss(_ deess: TrackDeEss, track: TrackID) -> Bool {
        defer { studio?.endPreview() }
        return setDeEss(deess, track: track)
    }

    /// The power switch. An off de-ess starts at `DeEss.standard`, with its frequency under the top
    /// of the slider; a de-ess with a value plays or is bypassed and keeps its values. A rate that
    /// takes no de-ess has no switch.
    func setDeEssPower(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let session = idleStudio?.session, let old = session.track(track)?.deess else { return }
        guard let value = old.value else {
            if on, let top = DeEss.hertzTop(sampleRate: session.sampleRate), let start = old.moved(top: top) {
                setDeEss(start, track: track)
            }
            return
        }
        setDeEss(TrackDeEss(value, isBypassed: !on), track: track)
    }
}
