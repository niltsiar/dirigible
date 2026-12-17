import Foundation

extension Session {
    /// Gives each track of `deesses` its de-ess (decision 0086). `off` removes the de-ess of its
    /// track. A frequency over the corner limit of the session rate is stored and plays no de-ess.
    /// An unknown track throws and changes nothing.
    public mutating func setDeEss(_ deesses: [TrackID: TrackDeEss]) throws(SessionError) {
        let indices = try deesses.map { id, deess throws(SessionError) in (try trackIndex(id), deess) }
        for (index, deess) in indices { tracks[index].deess = deess }
    }
}
