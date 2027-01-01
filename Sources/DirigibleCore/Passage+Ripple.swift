/// What a ripple did to the frames of one track.
enum TrackRipple {
    /// The ranges are sorted and do not overlap.
    case removed([Range<Frames>])
    /// Frames that came in at a frame. `longer` is the passage of the clip that a ripple trim made longer.
    case inserted(Frames, at: Frames, longer: PassageID?)

    /// A removed frame counts also under a neighbor. An insert at an end or at a covered frame is outside, and the
    /// audio that a ripple trim adds at an edge of the passage is a part of it.
    fileprivate func changes(_ passage: PassageID, in range: PassageRange) -> Bool {
        switch self {
        case .removed(let ranges): ranges.contains { $0.overlaps(range.full) }
        case .inserted(_, let frame, let longer):
            longer == passage || (range.visible.lowerBound < frame && frame < range.visible.upperBound)
        }
    }
}

extension Session {
    /// Gives each passage of the track at `index` its length after a ripple that cut the track (decision 0090).
    /// `before` is the session before the ripple. The frames that left the passage leave the reading that plays in
    /// the list too, and the same holds for frames that came in. Each linked clip gets its place as its position.
    /// So a swap still gives each other reading whole.
    ///
    /// A passage of `keeping`, one with a part on another track, and one with no clip left change nothing.
    mutating func settlePassages(
        on index: Int, after ripple: TrackRipple, of before: Session, keeping: Set<PassageID>,
        taken: inout Set<ClipID>
    ) throws(SessionError) {
        guard !passages.isEmpty else { return }
        // A ripple trim drag calls this at each event, so the other tracks are read only when a passage changes.
        let track = before.tracks[index]
        var parts: [PassageID: [Int]] = [:]
        for (at, clip) in track.clips.enumerated() {
            if let link = clip.link { parts[link.passage, default: []].append(at) }
        }
        var changed: [(at: Int, range: PassageRange)] = []
        for (at, passage) in passages.enumerated() where !keeping.contains(passage.id) {
            guard let own = parts[passage.id], let range = PassageRange(of: passage, linked: own, in: track.clips),
                ripple.changes(passage.id, in: range)
            else { continue }
            changed.append((at, range))
        }
        guard !changed.isEmpty else { return }

        let elsewhere = Set(
            before.tracks.lazy.filter { $0.id != track.id }.flatMap(\.clips).compactMap { $0.link?.passage })
        let lane = tracks[index].clips
        for (at, range) in changed where !elsewhere.contains(passages[at].id) {
            let passage = passages[at]
            let linked = lane.indices.filter { lane[$0].link?.passage == passage.id }
            guard !linked.isEmpty else { continue }

            var listed = ClipLane()
            listed.insert(sorted: before.listedClips(of: passage, on: track, in: range, taken: &taken))
            var (start, end) = (range.full.lowerBound, range.full.upperBound)
            // The unplaced frames are before `placed` and from `unplaced` on.
            var (placed, unplaced) = (start + range.unplacedAtStart, end - range.unplacedAtEnd)
            switch ripple {
            case .removed(let ranges):
                listed.rippleDelete(ranges) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
                (start, end) = (start.afterRippleDelete(of: ranges), end.afterRippleDelete(of: ranges))
                (placed, unplaced) = (placed.afterRippleDelete(of: ranges), unplaced.afterRippleDelete(of: ranges))
            case .inserted(let length, let frame, _):
                if let cut = listed.index(cutting: frame) {
                    let right = Self.derivedID(of: listed[cut].id, at: frame, taken: &taken)
                    listed.split(at: cut, frame: frame, rightID: right)
                }
                listed.shift(from: frame, by: length)
                end = end + length
                if placed > frame { placed = placed + length }
                if unplaced >= frame { unplaced = unplaced + length }
            }
            let present = Reading(number: passage.playing, clips: linked.map { lane[$0] } + listed, in: start..<end)
            passages[at] = try passage.replacing(
                present, playing: passage.playing, unplacedAtStart: placed - start, unplacedAtEnd: end - unplaced,
                files: files)
            tracks[index].clips.replace(
                linked.map { at in
                    var clip = lane[at]
                    clip.link = PassageLink(passage: passage.id, position: clip.start - start)
                    return (index: at, clip: clip)
                })
        }
    }
}
