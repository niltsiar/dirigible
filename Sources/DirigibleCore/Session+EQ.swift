import Foundation

extension Session {
    /// Gives each track of `eqs` its EQ (decision 0083 D1). The flat EQ removes the EQ of its track.
    /// An unknown track throws and changes nothing.
    public mutating func setEQ(_ eqs: [TrackID: TrackEQ]) throws(SessionError) {
        let indices = try eqs.map { id, eq throws(SessionError) in (try trackIndex(id), eq) }
        for (index, eq) in indices { tracks[index].eq = eq }
    }
}
