import DirigibleAudio
import DirigibleCore
import Foundation

extension TrackCompressor.Amount {
    /// The amount that the switch gives an off compressor: the middle of the dial, the start point
    /// for speech (decision 0084 D7).
    static let speech = try! TrackCompressor.Amount(50)

    /// The amount of a dial position: whole, inside 1 to 100.
    static func dial(_ position: Double) -> TrackCompressor.Amount {
        let range = TrackCompressor.Amount.range
        let whole = Int(min(Double(range.upperBound), max(Double(range.lowerBound), position)).rounded())
        return try! TrackCompressor.Amount(whole)
    }
}

extension TrackCompressor {
    /// The amount that the dial shows: an off compressor shows the start value of the power switch.
    var shown: Amount { amount ?? .speech }

    /// The compressor of the dial at `value`. The shown amount keeps the compressor as it is, with its
    /// bypass. Another amount plays it.
    func sliding(to value: Int) -> TrackCompressor {
        value == shown.value ? self : TrackCompressor(amount: .dial(Double(value)))
    }
}

/// The compressor dial and power switch of the effects popover (decision 0084 D7). Each change is
/// one studio edit, as an EQ edit, so a take refuses it.
extension SessionWindow {
    /// The compressor controls act on an idle studio, as the EQ controls: a take turns them off.
    func canChangeCompressor(_ track: TrackID) -> Bool { idleStudio?.session.track(track) != nil }

    /// One edit. A value equal to the session compressor makes no edit. Returns true for an edit.
    @discardableResult func setCompressor(_ compressor: TrackCompressor, track: TrackID) -> Bool {
        guard let old = idleStudio?.session.track(track)?.compressor, old != compressor else { return false }
        return edit(ripple: false) { session throws(SessionError) in
            try session.setCompressor([track: compressor])
        } != nil
    }

    /// A dial drag step: the Player and the record monitor play `compressor` with no edit and no
    /// autosave. With no play, only the monitor plays it. During a take the studio refuses it.
    func previewCompressor(_ compressor: TrackCompressor, track: TrackID) {
        try? studio?.previewCompressor(compressor, track: track)
    }

    /// The dial release: one edit with `compressor`, then the end of the preview, so a later edit or
    /// an undo plays the session value. Returns true for an edit.
    @discardableResult func commitCompressor(_ compressor: TrackCompressor, track: TrackID) -> Bool {
        defer { studio?.endPreview() }
        return setCompressor(compressor, track: track)
    }

    /// Sets the amount to `Amount.speech` and keeps the power state: an off compressor stays off. A
    /// reset joins the edit of `revision` as `resetEQGain` does.
    func resetCompressor(_ track: TrackID, joining revision: Int?, before: TrackCompressor?) {
        endDetailsEdit(track)
        guard let studio = idleStudio, let current = studio.session.track(track)?.compressor else { return }
        func reset(_ old: TrackCompressor) -> TrackCompressor {
            old == .off ? .off : TrackCompressor(amount: .speech, isBypassed: old.isBypassed)
        }
        guard let before, studio.sessionRevision == revision else {
            setCompressor(reset(current), track: track)
            return
        }
        do throws(StudioError) {
            try studio.amend { session throws(SessionError) in try session.setCompressor([track: reset(before)]) }
        } catch {
            alert = .error(error)
        }
    }

    /// The power switch. An off compressor starts at `Amount.speech`; a compressor with an amount
    /// plays or is bypassed and keeps its amount.
    func setCompressorPower(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let old = idleStudio?.session.track(track)?.compressor else { return }
        guard let amount = old.amount else {
            if on { setCompressor(TrackCompressor(amount: .speech), track: track) }
            return
        }
        setCompressor(TrackCompressor(amount: amount, isBypassed: !on), track: track)
    }
}
