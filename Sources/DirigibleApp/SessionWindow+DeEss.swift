import DirigibleAudio
import DirigibleCore
import Foundation

extension TrackDeEss {
    /// The values that the sliders show: the stored values, also a frequency over `top`, else the start
    /// values of the power switch. `top` is nil at a session rate that takes no de-ess.
    func shown(top: Int?) -> DeEss { value ?? top.flatMap { TrackDeEss.off.moved(top: $0)?.value } ?? .standard }

    /// The de-ess of a slider at `hertz` or `decibels`. The values that the sliders show keep the
    /// de-ess as it is, with its bypass. Another value plays it (`moved`).
    func sliding(hertz: Int? = nil, decibels: Int? = nil, top: Int?) -> TrackDeEss {
        let old = shown(top: top)
        guard let top, (hertz ?? old.hertz, decibels ?? old.decibels) != (old.hertz, old.decibels) else { return self }
        return moved(hertz: hertz, decibels: decibels, top: top) ?? self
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

    /// Sets the given value and keeps the other one and the power state: an off de-ess stays off, and a
    /// reset of the Amount keeps an inactive one inactive. A reset joins the edit of `revision` as
    /// `resetEQGain` does.
    func resetDeEss(
        hertz: Int? = nil, decibels: Int? = nil, track: TrackID, joining revision: Int?, before: TrackDeEss?
    ) {
        endDetailsEdit(track)
        guard let studio = idleStudio, let current = studio.session.track(track)?.deess else { return }
        func reset(_ old: TrackDeEss) -> TrackDeEss {
            old == .off ? .off : old.changed(hertz: hertz, decibels: decibels) ?? old
        }
        guard let before, studio.sessionRevision == revision else {
            setDeEss(reset(current), track: track)
            return
        }
        do throws(StudioError) {
            try studio.amend { session throws(SessionError) in try session.setDeEss([track: reset(before)]) }
        } catch {
            alert = .error(error)
        }
    }

    /// The power switch. On plays the de-ess with its frequency under the top of the slider, as a
    /// slider move does: an off de-ess starts at `DeEss.standard`, and an inactive one moves to the
    /// top. Off bypasses the de-ess and keeps its values. A rate that takes no de-ess has no switch.
    func setDeEssPower(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let session = idleStudio?.session, let old = session.track(track)?.deess else { return }
        if on {
            if let top = DeEss.hertzTop(sampleRate: session.sampleRate), let new = old.moved(top: top) {
                setDeEss(new, track: track)
            }
        } else if let value = old.value {
            setDeEss(TrackDeEss(value, isBypassed: true), track: track)
        }
    }
}
