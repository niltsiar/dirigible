import DirigibleCore
import Foundation

/// The part of the session and the tracks that a take over a selection records.
public struct RecordScope: Hashable, Sendable {
    public let range: Range<Frames>
    /// In session order, never empty.
    public let tracks: [TrackID]
}

/// Why a selection gives no `RecordScope`.
public enum RecordScopeRefusal: Error, Hashable, Sendable {
    /// No range with frames, no clip, or no track of the words left in the session.
    case noSelection
    /// The user chose no track, two or more tracks have an input, and none of them is armed.
    case noArmedTrack
    /// None of these tracks of the selection has an input.
    case noInput([TrackID])
    /// A clip that is not selected is between the selected clips, on this track.
    case otherClip(TrackID)
}

extension Selection {
    /// The tracks of `candidates` that the selection names, in session order: those that the user chose by
    /// their words, lanes, headers, or clips. When the user chose none, the only candidate, else the armed
    /// ones.
    public func namedTracks(among candidates: Set<TrackID>, armed: Set<TrackID>, in session: Session) -> [TrackID] {
        let marks = live(in: session).rangeMarks(in: session)
        let ordered = session.tracks.map(\.id).filter(candidates.contains)
        switch marks.trackSource {
        case .words(let words): return ordered.filter(words.contains)
        case .chosen where !marks.tracks.isEmpty: return ordered.filter(marks.tracks.contains)
        case .chosen, .byDefault, .pasted: return ordered.count == 1 ? ordered : ordered.filter(armed.contains)
        }
    }

    /// The range of the selection, and the tracks with an input that it names, armed or not. A word
    /// selection ends in the pause after its last word.
    public func recordScope(in session: Session, armed: Set<TrackID>) throws(RecordScopeRefusal) -> RecordScope {
        let source = live(in: session).marks?.trackSource
        guard let range = span(in: session), source != .words([]) else { throw .noSelection }
        let inputs = Set(session.tracks.filter { $0.route != nil }.map(\.id))
        let tracks = namedTracks(among: inputs, armed: armed, in: session)
        guard !tracks.isEmpty else {
            let all = Set(session.tracks.map(\.id))
            let named = namedTracks(among: all, armed: all, in: session)
            throw inputs.isDisjoint(with: named) ? RecordScopeRefusal.noInput(named) : .noArmedTrack
        }
        switch self {
        case .clips(let set):
            let other = tracks.first { id in
                session.track(id)?.clips.clips(overlapping: range).contains { !set.ids.contains($0.id) } == true
            }
            if let other { throw .otherClip(other) }
            return RecordScope(range: range, tracks: tracks)
        case .range:
            guard case .words = source else { return RecordScope(range: range, tracks: tracks) }
            let end = Self.pauseEnd(after: range.upperBound, on: tracks, in: session)
            return RecordScope(range: range.lowerBound..<end, tracks: tracks)
        }
    }

    /// The end of a take over words that end at `end`, so that a slower reading keeps its last word: 1 s
    /// later, but 50 ms before the next word and the next clip start on `tracks`, and never before `end`. An
    /// `end` that is not the end of a word is one that the user set, and it stays.
    private static func pauseEnd(after end: Frames, on tracks: [TrackID], in session: Session) -> Frames {
        let margin = Frames(session.sampleRate / 20)
        let latest = end + Frames(session.sampleRate)
        let words = session.words(in: (end - 1)..<(latest + margin), on: tracks).map(\.range)
        guard words.contains(where: { $0.upperBound == end }) else { return end }
        let clips = tracks.compactMap(session.track).flatMap { $0.clips.map(\.start) }
        let next = (words.map(\.lowerBound) + clips).filter { $0 >= end }.min()
        return next.map { max(end, min(latest, $0 - margin)) } ?? latest
    }
}
