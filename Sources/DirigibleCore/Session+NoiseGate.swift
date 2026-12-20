import Foundation

extension Session {
    /// Gives each track of `gates` its noise gate (decision 0088 D1). `off` removes the noise gate of
    /// its track. An unknown track throws and changes nothing.
    public mutating func setNoiseGate(_ gates: [TrackID: TrackNoiseGate]) throws(SessionError) {
        let indices = try gates.map { id, gate throws(SessionError) in (try trackIndex(id), gate) }
        for (index, gate) in indices { tracks[index].noiseGate = gate }
    }
}
