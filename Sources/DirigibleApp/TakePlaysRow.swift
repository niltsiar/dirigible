import DirigibleAudio
import DirigibleCore

extension SessionWindow {
    /// The row that the last take over a range plays (decision 0023), or nil. It shows while this take or its automatic
    /// level is the change that Undo takes back, so an Undo and a later edit remove it, and a Redo brings it back.
    func takePlaysRow(_ studio: Studio) -> WindowBanner? {
        guard let take = timeline.rangeTake, studio.undoName == .record || studio.undoName == .autoLevel,
            studio.lastTake.map({ $0.take == take || $0.isCancelled }) ?? true
        else { return nil }
        // The chrome loop asks at each play tick.
        if let cached = takePlaysCache, cached.take == take, cached.revision == studio.sessionRevision {
            return cached.row
        }
        let row = takePlaysBanner(take, in: studio.session)
        takePlaysCache = (take, studio.sessionRevision, row)
        return row
    }
}

/// The row of `take`, or nil when no clip of it is on the timeline, or when a later take has one: Undo then takes back
/// that take.
func takePlaysBanner(_ take: Int, in session: Session) -> WindowBanner? {
    func takes(_ track: Track) -> Set<Int> {
        Set(track.clips.compactMap { SegmentName(id: $0.id.rawValue)?.take })
    }
    guard session.tracks.flatMap(takes).max() == take else { return nil }
    let recorded = session.tracks.filter { takes($0).contains(take) }
    return .takePlays(take: take, tracks: recorded.map(\.name), lacksWords: recorded.contains(where: session.hasWords))
}

extension Session {
    /// True when a transcript has words of the audio of `track`, also of a reading that a take replaced. A new take has
    /// no words of its own.
    fileprivate func hasWords(_ track: Track) -> Bool {
        let linked = Set(track.clips.compactMap { $0.link?.passage })
        let replaced = passages.filter { linked.contains($0.id) }.flatMap(\.readings).flatMap(\.clips)
        let read = Dictionary(grouping: Array(track.clips) + replaced, by: \.file)
            .mapValues { clips in clips.map { $0.offset..<($0.offset + $0.length) } }
        return hasOtherWords(in: read, job: JobTranscripts())
    }
}
