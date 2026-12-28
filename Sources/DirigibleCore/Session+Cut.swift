import Foundation

/// The markers of a Cut and of its paste (Rule M, decision 0037). A flag is a marker or a chapter that a
/// Cut left in the session.
extension Session {
    /// Cut: the excerpt of `range` on `source`, and then a Ripple Delete of `range` on `tracks`, in one
    /// edit. When `tracks` holds every track, the excerpt carries each marker of the range with its kind
    /// and its place. The flag of each one gets the new ID that the excerpt has, so a paste finds no
    /// marker that an undo of the Cut brings back. A chapter with no audio after the Cut becomes a plain
    /// marker: at the join (`joinChapters`), or at the session end. A throw changes nothing.
    package mutating func cut(
        _ range: Range<Frames>, copying source: [TrackID], on tracks: [TrackID], naming: [TrackID]
    ) throws(SessionError) -> Excerpt {
        var clipboard = try excerpt(of: range, on: source)
        var copy = self
        if listsEveryTrack(tracks) {
            let inside = sortedMarkers.filter { range.contains($0.position) }
            // At one frame, the first chapter by ID has the title, so the new IDs keep the order.
            let ids = inside.map { _ in MarkerID() }.sorted()
            for (marker, id) in zip(inside, ids) {
                var flag = marker.copy(id: id)
                try copy.removeMarker(marker.id)
                try copy.setMarker(flag)
                flag.position = marker.position - range.lowerBound
                clipboard.markers.append(flag)
            }
        }
        try copy.rippleDelete(range, on: tracks, naming: naming)
        let end = copy.end
        for id in clipboard.markers.map(\.id) {
            guard var flag = copy.markers[id], flag.position >= end else { continue }
            flag.kind = .marker
            try copy.setMarker(flag)
        }
        self = copy
        return clipboard
    }

    /// The chapter of the audio at `frame`: the last one at or before it, and at a tie the first by ID,
    /// as in `chapterList(in:)`. Nil when no audio is at `frame` or after it.
    func chapter(ofAudioAt frame: Frames) -> MarkerID? {
        guard frame < end else { return nil }
        return markers.values.filter { $0.kind == .chapter && $0.position <= frame }
            .max { ($0.position, $1.id) < ($1.position, $0.id) }?.id
    }

    /// The markers of `excerpt` after its clips are in the block at `start`. Each flag of the Cut moves
    /// to its place in the block, with its present name, link, and image, and with the kind of the
    /// excerpt. A marker with no flag comes from the excerpt. Each one gets a new ID. A flag stays when
    /// the longer part of its chapter is there. When a chapter comes in and the edit `replacesAudio` of
    /// each track in the block, no older chapter stays from the first new one to the block end: `after`,
    /// the chapter of the audio after the block before the edit, moves to the block end, and each other
    /// one becomes a plain marker. When other audio stays in the block, each older chapter stays, and a
    /// new one at its frame comes as a plain marker.
    mutating func placeMarkers(
        of excerpt: Excerpt, at start: Frames, chapterAfter after: MarkerID?, replacesAudio: Bool
    ) throws(SessionError) {
        let block = start..<(start + excerpt.length)
        let staying = Set(
            excerpt.markers.filter { keepsFlag(of: $0, in: excerpt, block: block, replacesAudio: replacesAudio) }
                .map(\.id))
        var placed = Set<MarkerID>()
        var chapters = Set<Frames>()
        if !replacesAudio {
            let cut = Set(excerpt.markers.map(\.id)).subtracting(staying)
            chapters = Set(markers.values.filter { $0.kind == .chapter && !cut.contains($0.id) }.map(\.position))
        }
        for marker in excerpt.markers where !staying.contains(marker.id) {
            let flag = markers[marker.id]
            if flag != nil { try removeMarker(marker.id) }
            var new = (flag ?? marker).copy()
            new.position = start + marker.position
            // Of two chapters at one frame, the first stays a chapter.
            let isSecond = marker.kind == .chapter && !chapters.insert(new.position).inserted
            new.kind = isSecond ? .marker : marker.kind
            try setMarker(new)
            placed.insert(new.id)
        }
        guard replacesAudio, let first = chapters.min() else { return }
        for var chapter in markers.values
        where chapter.kind == .chapter && block.contains(chapter.position) && !placed.contains(chapter.id) {
            if chapter.id == after {
                chapter.position = block.upperBound
            } else if chapter.position >= first {
                chapter.kind = .marker
            } else {
                continue
            }
            try setMarker(chapter)
        }
    }

    /// True when the longer part of the cut chapter `marker` is at its flag: the flag is a chapter, the
    /// block does not replace its audio, and its part, up to the next chapter or the session end, is as
    /// long as the part in the excerpt or longer. A flag at the block end moves: an Insert at the join
    /// puts it there.
    private func keepsFlag(
        of marker: Marker, in excerpt: Excerpt, block: Range<Frames>, replacesAudio: Bool
    ) -> Bool {
        guard marker.kind == .chapter, let flag = markers[marker.id], flag.kind == .chapter,
            flag.position != block.upperBound, !(replacesAudio && block.contains(flag.position))
        else { return false }
        let next = markers.values.filter { $0.kind == .chapter && $0.position > flag.position }.map(\.position).min()
        return (next ?? max(end, flag.position)) - flag.position >= excerpt.length - marker.position
    }
}

extension Marker {
    /// The same marker with another ID.
    func copy(id: MarkerID = MarkerID()) -> Marker {
        Marker(id: id, name: name, position: position, kind: kind, url: url, image: image)
    }
}
