import Foundation

extension Session {
    /// Gives each track of `compressors` its compressor (decision 0084 D1). `off` removes the
    /// compressor of its track. An unknown track throws and changes nothing.
    public mutating func setCompressor(_ compressors: [TrackID: TrackCompressor]) throws(SessionError) {
        let indices = try compressors.map { id, compressor throws(SessionError) in (try trackIndex(id), compressor) }
        for (index, compressor) in indices { tracks[index].compressor = compressor }
    }
}
