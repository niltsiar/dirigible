import DirigibleCore

/// Why a job leaves out a track. A track with two reasons gets the first one in this order.
public enum TranscribeSkip: Hashable, Sendable {
    /// The session has no track with this ID.
    case gone
    case noClip
    /// It is muted or not soloed. Only `TranscribePlan` gives this reason: the state at the start counts.
    case unheard
    /// Its audio has words of a transcript that the job did not write, and the job does not replace them.
    case hasWords
}

/// A track that a job or its plan left out.
public struct SkippedTrack: Hashable, Sendable {
    public let track: TrackID
    public let reason: TranscribeSkip
}

/// The tracks of a Transcribe All Tracks job and the tracks that it leaves out, both in session order.
public struct TranscribePlan: Hashable, Sendable {
    public let tracks: [TrackID]
    public let skipped: [SkippedTrack]
    /// The tracks of the job that have words now, so the job replaces them. Empty with no `replace`.
    public let replacing: Set<TrackID>

    public init(_ session: Session, replace: Bool) {
        let heard = Set(session.heardTracks(in: nil).map(\.id))
        var (tracks, skipped, replacing): ([TrackID], [SkippedTrack], Set<TrackID>) = ([], [], [])
        for id in session.tracks.map(\.id) {
            let skip = session.transcribeSkip(id, replace: false, job: JobTranscripts())
            let reason = skip == .noClip || heard.contains(id) ? skip : .unheard
            if replace, reason == .hasWords { replacing.insert(id) }
            if let reason, !replacing.contains(id) {
                skipped.append(SkippedTrack(track: id, reason: reason))
            } else {
                tracks.append(id)
            }
        }
        (self.tracks, self.skipped, self.replacing) = (tracks, skipped, replacing)
    }
}

extension Session {
    /// The frames that a job reads for the track `id`: the weight of the track in the progress of the job.
    package func transcribeLength(_ id: TrackID) -> Int {
        track(id).map { SpanMap(clips: $0.clips, session: self).length.count } ?? 0
    }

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
