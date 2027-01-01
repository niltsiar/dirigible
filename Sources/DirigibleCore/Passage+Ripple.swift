/// What a ripple did to the frames of one track.
enum TrackRipple {
    /// The ranges are sorted and do not overlap.
    case removed([Range<Frames>])
    /// Frames that came in at a frame. `longer` is the clip that a ripple trim made longer, as it was before, and the
    /// trimmed edge.
    case inserted(Frames, at: Frames, longer: (clip: Clip, edge: Fades.Edge)?)

    /// A removed frame counts also under a neighbor. An insert at an end or at a covered frame is outside, and the
    /// audio that a ripple trim adds at an edge of the passage is a part of it.
    fileprivate func changes(_ passage: PassageID, in range: PassageRange) -> Bool {
        switch self {
        case .removed(let ranges): ranges.contains { $0.overlaps(range.full) }
        case .inserted(_, let frame, let longer):
            longer?.clip.link?.passage == passage
                || (range.visible.lowerBound < frame && frame < range.visible.upperBound)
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

            var listed = before.listedClips(of: passage, on: track, in: range, taken: &taken)
            var (start, end) = (range.full.lowerBound, range.full.upperBound)
            // The unplaced frames are before `placed` and from `unplaced` on.
            var (placed, unplaced) = (start + range.unplacedAtStart, end - range.unplacedAtEnd)
            switch ripple {
            case .removed(let ranges):
                var cut = ClipLane()
                cut.insert(sorted: listed)
                cut.rippleDelete(ranges) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
                listed = Array(cut)
                (start, end) = (start.afterRippleDelete(of: ranges), end.afterRippleDelete(of: ranges))
                (placed, unplaced) = (placed.afterRippleDelete(of: ranges), unplaced.afterRippleDelete(of: ranges))
            case .inserted(let length, let frame, let longer):
                let own = track.clips.filter { $0.link?.passage == passage.id }
                let (first, last) = (own[0].start, own[own.count - 1].end + length)
                var (front, back) = (listed.filter { $0.start < first }, listed.filter { $0.start >= first })
                // The silence of an insert in the unplaced frames goes outside the listed clips of that edge.
                if frame < placed { (front, placed) = (front.moved(by: length), placed + length) }
                if frame <= unplaced { (back, unplaced) = (back.moved(by: length), unplaced + length) }
                end = end + length
                if let (clip, edge) = longer, let link = clip.link, link.passage == passage.id {
                    // The frames that the clip plays over another part of the passage do not count in `move`.
                    switch edge {
                    case .start:
                        let place = start + link.position
                        let move = length - max(.zero, place - first)
                        let count = before.joined(front.reversed(), to: clip, at: place)
                        guard move > .zero, count > 0 else { break }
                        let near = front.suffix(count).parts(in: start..<max(start, first - move))
                        front = front.dropLast(count) + near.moved(by: move)
                        if placed > start { placed = min(placed + move, first) }
                    case .end:
                        let place = end - passage.playingReading.length + link.position
                        let move = length - max(.zero, last - (place + clip.length))
                        let count = before.joined(back, to: clip, at: place)
                        guard move > .zero, count > 0 else { break }
                        let near = back.prefix(count).parts(in: min(end, last + move)..<end)
                        back = near.moved(by: .zero - move) + back.dropFirst(count)
                        if unplaced < end { unplaced = max(unplaced - move, last) }
                    }
                }
                listed = front + back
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

    /// The count of the `listed` clips, from the one beside the linked clips outward, that go on into `clip` in its
    /// root file when `clip` starts at `place`.
    private func joined(_ listed: some Sequence<Clip>, to clip: Clip, at place: Frames) -> Int {
        func line(_ clip: Clip, at start: Frames) -> (FileID, Frames) {
            let root = self.root(of: clip.file)
            return (root.file, clip.offset + root.offset - start)
        }
        let own = line(clip, at: place)
        return listed.prefix { line($0, at: $0.start) == own }.count
    }
}

extension Sequence<Clip> {
    fileprivate func moved(by frames: Frames) -> [Clip] {
        map { clip in
            var clip = clip
            clip.start = clip.start + frames
            return clip
        }
    }
}
