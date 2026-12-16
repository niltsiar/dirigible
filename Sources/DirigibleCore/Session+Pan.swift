import Foundation

extension Session {
    /// Gives the track `id` the pan `pan` (decision 0085 D1). An unknown track throws and changes
    /// nothing.
    public mutating func setPan(_ pan: TrackPan, track id: TrackID) throws(SessionError) {
        tracks[try trackIndex(id)].pan = pan
    }
}
