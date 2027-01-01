import DirigibleCore
import Foundation

/// The selection of a window (decision 0038): a range (in, out, tracks) or a set of clips. The two
/// kinds are never active together. Window state in `SessionWindow`, never in `Session`.
public enum Selection: Hashable, Sendable {
    /// `.range(Marks())` is no selection.
    case range(Marks)
    /// The clips of a click on a clip, or of Command-click.
    case clips(ClipSet)

    public static let none = Selection.range(Marks())

    /// The range; nil for a clip set, so a range edit does nothing for it.
    public var marks: Marks? {
        if case .range(let marks) = self { return marks }
        return nil
    }

    /// True for a range with no frames or no live track, and for a set with no live clip.
    public func isEmpty(in session: Session) -> Bool {
        switch self {
        case .range(let marks): marks.selection(in: session) == nil
        case .clips: selectedClips(in: session).isEmpty
        }
    }

    /// The range as `Marks.live`, and `none` for a set with no clip left in `session`. It runs at each
    /// mouse move, so another set stays as it is, and the search stops at its first clip.
    public func live(in session: Session) -> Selection {
        switch self {
        case .range(let marks): return .range(marks.live(in: session))
        case .clips(let set):
            let isLive = session.tracks.contains { $0.clips.contains { set.ids.contains($0.id) } }
            return isLive ? self : .none
        }
    }

    /// The selected clips in session order, with their lanes: the set clips that the session
    /// still has, or the clips that the range holds whole. Every Core call on a clip set takes its
    /// IDs from here, so a stale ID never reaches Core.
    public func selectedClips(in session: Session) -> [(clip: Clip, lane: Int)] {
        switch self {
        case .range(let marks): return marks.heldClips(in: session)
        case .clips(let set):
            return session.tracks.indices.flatMap { lane in
                session.tracks[lane].clips.filter { set.ids.contains($0.id) }.map { ($0, lane) }
            }
        }
    }

    /// Command-click on a clip: the selected clips with the clip added, or removed when it is in
    /// them. No clip left gives no selection.
    public func toggling(_ clip: ClipID, in session: Session) -> Selection {
        var ids = Set(selectedClips(in: session).map(\.clip.id))
        if ids.remove(clip) == nil { ids.insert(clip) }
        return ClipSet(ids).map { .clips($0) } ?? .none
    }

    /// The tracks that the headers show as selected, in session order: the live tracks of a
    /// range, also with no points. A clip set picks clips, not tracks, so it gives none (decision
    /// 0038).
    public func headerTracks(in session: Session) -> [TrackID] {
        guard let marks else { return [] }
        return session.tracks.map(\.id).filter(marks.tracks.contains)
    }

    /// A click on the header of `track`. A range keeps its points; a clip set becomes a range with
    /// no points. Command toggles the track. Shift spans the tracks in session order from the
    /// selected tracks, or the tracks of the words, to `track`. It names only the span from the named tracks.
    public func clickingHeader(_ track: TrackID, command: Bool, shift: Bool, in session: Session) -> Selection {
        let marks = live(in: session).marks ?? Marks()
        if command { return .range(marks.toggled(track)) }
        func span(from tracks: Set<TrackID>) -> Set<TrackID> {
            let ends = tracks.union([track])
            let lanes = session.tracks.indices.filter { ends.contains(session.tracks[$0].id) }
            guard shift, let first = lanes.first, let last = lanes.last else { return [track] }
            return Set(session.tracks[first...last].map(\.id))
        }
        return .range(
            Marks(
                inPoint: marks.inPoint, outPoint: marks.outPoint, tracks: span(from: marks.pickedTracks),
                records: .named(span(from: marks.records.tracks))))
    }
}

/// The clips of a clip selection: never empty. An ID that an undo removed stays until the next read
/// drops it.
public struct ClipSet: Hashable, Sendable {
    public let ids: Set<ClipID>

    /// Nil when `ids` is empty.
    public init?(_ ids: Set<ClipID>) {
        guard !ids.isEmpty else { return nil }
        self.ids = ids
    }

    /// The set of one clip.
    public init(_ id: ClipID) { ids = [id] }
}
