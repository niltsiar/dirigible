import DirigibleCore

/// Why a job passes over a track.
public enum TranscribeSkip: Hashable, Sendable {
    /// The session has no track with this ID.
    case gone
    case noClip
    /// Its audio has words of a transcript that the job did not write, and the job does not replace them.
    case hasWords
}

/// A track that a job passed over.
public struct SkippedTrack: Hashable, Sendable {
    public let track: TrackID
    public let reason: TranscribeSkip
}

extension Session {
    /// Why a job passes over the track `id` at its turn: it is gone, it has no clip, or, with no `replace`, its
    /// audio has a word of a transcript that is not of `job` (`hasOtherWords`). Else nil.
    package func transcribeSkip(_ id: TrackID, replace: Bool, job: JobTranscripts) -> TranscribeSkip? {
        guard let track = track(id) else { return .gone }
        guard !track.clips.isEmpty else { return .noClip }
        guard !replace else { return nil }
        let read = Dictionary(grouping: track.clips, by: \.file).mapValues { clips in
            clips.map { $0.offset..<($0.offset + $0.length) }
        }
        return hasOtherWords(in: read, job: job) ? .hasWords : nil
    }
}
