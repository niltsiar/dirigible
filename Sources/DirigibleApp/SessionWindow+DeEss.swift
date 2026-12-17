import DirigibleAudio
import DirigibleCore
import Foundation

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
