import DirigibleAudio
import DirigibleCore
import Foundation

extension TrackNoiseGate {
    /// The noise gate after a slider moves `threshold` or `range`: the other value stays and the
    /// noise gate plays (a bypassed one plays again). An off noise gate starts from
    /// `NoiseGate.standard`. Nil when a value is outside its range.
    func moved(threshold: Int? = nil, range: Int? = nil) -> TrackNoiseGate? {
        changed(threshold: threshold, range: range).map { TrackNoiseGate($0.value) }
    }

    /// The noise gate of a slider at `threshold` or `range`. The values that the sliders show keep the
    /// noise gate as it is, with its bypass. Another value plays it.
    func sliding(threshold: Int? = nil, range: Int? = nil) -> TrackNoiseGate {
        let shown = value ?? .standard
        guard (threshold ?? shown.threshold, range ?? shown.range) != (shown.threshold, shown.range) else {
            return self
        }
        return moved(threshold: threshold, range: range) ?? self
    }
}

/// The Noise Gate controls of the effects popover (decision 0088). Each change is one studio edit, as
/// an EQ edit, so a take refuses it.
extension SessionWindow {
    /// The noise gate controls act on an idle studio, as the EQ controls: a take turns them off.
    func canChangeNoiseGate(_ track: TrackID) -> Bool { idleStudio?.session.track(track) != nil }

    /// One edit. A value equal to the session noise gate makes no edit. Returns true for an edit.
    @discardableResult func setNoiseGate(_ gate: TrackNoiseGate, track: TrackID) -> Bool {
        guard let old = idleStudio?.session.track(track)?.noiseGate, old != gate else { return false }
        return edit(ripple: false) { session throws(SessionError) in
            try session.setNoiseGate([track: gate])
        } != nil
    }

    /// A slider drag step: the Player and the record monitor play `gate` with no edit and no
    /// autosave. With no play, only the monitor plays it. During a take the studio refuses it.
    func previewNoiseGate(_ gate: TrackNoiseGate, track: TrackID) {
        try? studio?.previewNoiseGate(gate, track: track)
    }

    /// The slider release: one edit with `gate`, then the end of the preview, so a later edit or an
    /// undo plays the session value. Returns true for an edit.
    @discardableResult func commitNoiseGate(_ gate: TrackNoiseGate, track: TrackID) -> Bool {
        defer { studio?.endPreview() }
        return setNoiseGate(gate, track: track)
    }

    /// Sets the given value and keeps the other one and the power state: an off noise gate stays off. A
    /// reset joins the edit of `revision` as `resetEQGain` does.
    func resetNoiseGate(
        threshold: Int? = nil, range: Int? = nil, track: TrackID, joining revision: Int?, before: TrackNoiseGate?
    ) {
        endDetailsEdit(track)
        guard let studio = idleStudio, let current = studio.session.track(track)?.noiseGate else { return }
        func reset(_ old: TrackNoiseGate) -> TrackNoiseGate {
            old == .off ? .off : old.changed(threshold: threshold, range: range) ?? old
        }
        guard let before, studio.sessionRevision == revision else {
            setNoiseGate(reset(current), track: track)
            return
        }
        do throws(StudioError) {
            try studio.amend { session throws(SessionError) in try session.setNoiseGate([track: reset(before)]) }
        } catch {
            alert = .error(error)
        }
    }

    /// The power switch. On starts an off noise gate at `NoiseGate.standard` and plays a bypassed one
    /// again. Off bypasses the noise gate and keeps its values.
    func setNoiseGatePower(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let old = idleStudio?.session.track(track)?.noiseGate else { return }
        if on {
            if let new = old.moved() { setNoiseGate(new, track: track) }
        } else if let value = old.value {
            setNoiseGate(TrackNoiseGate(value, isBypassed: true), track: track)
        }
    }
}
