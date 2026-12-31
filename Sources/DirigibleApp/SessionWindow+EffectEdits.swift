import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The edits that the effect sliders of the popover share (decision 0083 D7). Each one ends the Details
/// edit of the EQ first (`endDetailsEdit`), so a typed value is an edit of its own before it.
extension SessionWindow {
    /// The effect controls of a track act on an idle studio with no archive: a take turns them off, and
    /// so does an archived session, which refuses each edit (decision 0072).
    func canChangeEffects(_ track: TrackID) -> Bool { canType && studio?.session.track(track) != nil }

    /// The edits of a slider that changes `value` of `track` with `slide`. A drag step and a release read
    /// the session, so an edit of an agent stays. `before` gets the value of just before a release, for the
    /// reset of a double-click.
    func sliderEdits<Value>(
        _ value: KeyPath<Track, Value>, track: TrackID, before: Binding<Value?>,
        slide: @escaping (Value, Int) -> Value, preview: @escaping @MainActor (Value, TrackID) -> Void,
        commit: @escaping @MainActor (Value, TrackID) -> Bool, reset: @escaping (Int?) -> Void
    ) -> EffectSliderEdits {
        EffectSliderEdits(
            preview: { [self] number in
                endDetailsEdit(track)
                guard let old = studio?.session.track(track)?[keyPath: value] else { return }
                preview(slide(old, number), track)
            },
            commit: { [self] number in
                endDetailsEdit(track)
                guard let old = studio?.session.track(track)?[keyPath: value] else {
                    studio?.endPreview()
                    return nil
                }
                before.wrappedValue = old
                return commit(slide(old, number), track) ? studio?.sessionRevision : nil
            },
            reset: reset)
    }

    /// Resets `value` of `track` with `reset`, which gets the value to start from. With the `revision` of
    /// the edit that the first click of a double-click made, the reset joins that edit and starts from
    /// `before`, the value of before that click. Else it is an edit of its own on the session value.
    func resetEffect<Value>(
        _ value: KeyPath<Track, Value>, track: TrackID, joining revision: Int?, before: Value?,
        _ reset: (inout Session, Value) throws(SessionError) -> Void
    ) {
        endDetailsEdit(track)
        guard let studio = idleStudio, let current = studio.session.track(track)?[keyPath: value] else { return }
        guard let before, studio.sessionRevision == revision else {
            edit(ripple: false) { session throws(SessionError) in try reset(&session, current) }
            return
        }
        do throws(StudioError) {
            try studio.amend { session throws(SessionError) in try reset(&session, before) }
        } catch {
            alert = .error(error)
        }
    }
}
