import DirigibleAudio
import DirigibleCore

/// The track pan (decision 0085): the dial of a header row, its VoiceOver actions, and the Center
/// Pan item of the header menu. Each edit goes through `changeMix`, so it acts during a take too.
extension SessionWindow {
    /// A dial drag step: the monitor and the Player play `pan` with no edit and no autosave.
    func previewPan(_ pan: TrackPan, track: TrackID) {
        try? studio?.preview(.pan(pan), track: track)
    }

    /// The dial mouse-up: one edit with `pan`, then the end of the preview. Returns true for an edit.
    @discardableResult func commitPan(_ pan: TrackPan, track: TrackID) -> Bool {
        defer { studio?.endPreview() }
        guard let studio, studio.session.track(track).map({ $0.pan != pan }) == true else { return false }
        return changeMix(.pans([track: pan]))
    }

    /// Sets C. With `revision`, the reset joins the edit of that session revision: the first click
    /// of a double-click.
    func resetPan(_ track: TrackID, joining revision: Int? = nil) {
        setPan(.center, tracks: [track], joining: revision)
    }

    /// Sets each of `tracks` that is not at `pan` to `pan`, in one edit.
    func setPan(_ pan: TrackPan, tracks: [TrackID], joining revision: Int? = nil) {
        guard let session = studio?.session else { return }
        let changed = tracks.filter { session.track($0).map { $0.pan != pan } == true }
        guard !changed.isEmpty else { return }
        changeMix(
            .pans(Dictionary(changed.map { ($0, pan) }, uniquingKeysWith: { first, _ in first })), joining: revision)
    }

    /// Moves the pan of `track` by `delta` steps toward R, in one edit. A step stops at each end.
    func stepPan(by delta: Int, track: TrackID) {
        guard let position = studio?.session.track(track)?.pan.position else { return }
        let range = TrackPan.range
        guard let pan = try? TrackPan(min(range.upperBound, max(range.lowerBound, position + delta))) else { return }
        setPan(pan, tracks: [track])
    }

    /// The tracks of the header menu of `track` whose pan is not C: Center Pan shows when there is one.
    func centerPanTracks(_ track: TrackID) -> [TrackID] {
        guard let session = studio?.session else { return [] }
        return headerMenuTracks(track).filter { session.track($0).map { $0.pan != .center } == true }
    }

    /// The title of the center item of the header menu of `track`: the word of the row layout, as
    /// the dial label.
    func centerPanTitle(_ track: TrackID) -> L10n {
        studio?.session.track(track)?.layout == .stereo ? .menuTrackCenterBalance : .menuTrackCenterPan
    }
}
