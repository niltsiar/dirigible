extension Session {
    /// Keeps the audio that a take over a range replaced on `track`, as a reading of a passage (decision 0090). The
    /// session has the clips of the take, and `before` is the session without them. The take replaced `range` of
    /// `before`, and the later audio moved by `move`.
    ///
    /// The take is the new reading, and it plays. Each passage that the take joins (`joinedPassages(of:over:on:)`) goes
    /// into the earliest one, and each older reading grows to the full range with the audio that played around its
    /// passage. With none, the take makes a passage with the first free ID of `id`, `id`-2, and so on. A take over
    /// silence makes none and returns false. No sound of the timeline changes. A throw changes nothing.
    @discardableResult
    package mutating func storeReading(
        of before: Session, replaced range: Range<Frames>, movedBy move: Frames, on track: TrackID, id: PassageID
    ) throws(SessionError) -> Bool {
        let index = try trackIndex(track)
        let old = before.tracks[try before.trackIndex(track)]
        let (joined, span) = before.joinedPassages(of: passages, over: range, on: old)
        var taken = takenClipIDs.union(before.takenClipIDs)

        // Two passages can have unplaced frames in one gap. The earliest passage comes last, so its frames stay.
        var unplaced = ClipLane()
        for join in joined.reversed() {
            for clip in before.unplacedClips(of: join, on: old, taken: &taken) {
                unplaced.overwrite(with: clip) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
            }
        }
        let replaced = Self.withOwnIDs(old.clips.parts(in: span, movedBy: .zero) + unplaced, taken: &taken)
        guard !replaced.isEmpty else { return false }

        var copy = self
        let present = span.lowerBound..<(span.upperBound + move)
        for frame in [present.lowerBound, present.upperBound] {
            guard let cut = copy.tracks[index].clips.index(cutting: frame) else { continue }
            let right = Self.derivedID(of: copy.tracks[index].clips[cut].id, at: frame, taken: &taken)
            copy.tracks[index].clips.split(at: cut, frame: frame, rightID: right)
        }

        var readings: [Reading] = []
        var highest = joined.isEmpty ? 1 : 0
        for join in joined {
            for reading in join.passage.readings where reading.number != join.passage.playing {
                readings.append(
                    join.extended(reading, number: highest + reading.number, to: span, of: old, taken: &taken))
            }
            highest += join.passage.readings.map(\.number).max()!
        }
        let (first, playing) = (joined.first?.passage, highest + 1)
        readings.append(Reading(number: first?.playing ?? 1, clips: replaced, in: span))
        readings.append(
            Reading(
                number: playing, clips: copy.tracks[index].clips.parts(in: present, movedBy: .zero), in: present))
        let passage = try Passage(
            id: first?.id ?? freePassageID(id), layout: old.layout, playing: playing,
            readings: readings.sorted { $0.number < $1.number }, files: files)

        let released = Set(joined.map(\.passage.id))
        copy.release(released)
        copy.link(present, of: index, to: passage.id)
        if let at = copy.passages.firstIndex(where: { $0.id == passage.id }) {
            copy.passages[at] = passage
            copy.passages.removeAll { $0.id != passage.id && released.contains($0.id) }
        } else {
            copy.passages.append(passage)
        }
        self = copy
        return true
    }

    /// The passages that `storeReading` joins for a take over `range` of `track`.
    package func joinedPassages(over range: Range<Frames>, on track: TrackID) -> Set<PassageID> {
        guard let track = self.track(track) else { return [] }
        return Set(joinedPassages(of: passages, over: range, on: track).joined.map(\.passage.id))
    }

    /// The first marker or clip start of a follow track that a take over `range` of `track` moves by `move` with the
    /// later audio, and that a swap back to the replaced reading leaves at another frame. The take moves the points from
    /// the end of `range` on, and the swap those from the end of the joined range on.
    package func pointToLose(
        inTakeOver range: Range<Frames>, movedBy move: Frames, on track: TrackID
    ) -> Frames? {
        guard move != .zero, let own = self.track(track) else { return nil }
        let span = joinedPassages(of: passages, over: range, on: own).span
        let changed = span.upperBound - (range.upperBound + min(move, .zero))
        return pointToLose(
            after: PassageRange(full: span, visible: span, unplacedAtStart: .zero, unplacedAtEnd: changed),
            movedBy: move, on: track)
    }

    /// The passages that a take over `range` of `track` joins, the earliest first, and the range of them all. A passage
    /// joins when its visible range shares a frame with the joined range, which then grows to it.
    ///
    /// Only a passage that `present` has as it is here can join. So a passage with parts on two armed tracks goes with
    /// the first one.
    private func joinedPassages(
        of present: [Passage], over range: Range<Frames>, on track: Track
    ) -> (joined: [JoinedPassage], span: Range<Frames>) {
        var rest: [JoinedPassage] = []
        for passage in passages where present.contains(passage) {
            guard let own = passageRange(passage.id, on: track.id),
                let first = track.clips.first(where: { $0.link?.passage == passage.id })
            else { continue }
            rest.append(JoinedPassage(passage: passage, range: own, start: first.start))
        }
        var (joined, span): ([JoinedPassage], Range<Frames>) = ([], range)
        while let next = rest.firstIndex(where: { $0.range.visible.overlaps(span) }) {
            let join = rest.remove(at: next)
            let visible = join.range.visible
            span = min(span.lowerBound, visible.lowerBound)..<max(span.upperBound, visible.upperBound)
            joined.append(join)
        }
        return (joined.sorted { $0.start < $1.start }, span)
    }

    /// The frames of the reading that plays that the last swap did not place and that no neighbor covers now, at
    /// their places on the timeline. They are silent there.
    private func unplacedClips(of joined: JoinedPassage, on track: Track, taken: inout Set<ClipID>) -> [Clip] {
        listedClips(of: joined.passage, on: track, in: joined.range, taken: &taken)
            .parts(in: joined.range.visible, movedBy: .zero)
    }

    /// Gives each clip of the track at `index` that is in `range` its place there as its link.
    private mutating func link(_ range: Range<Frames>, of index: Int, to passage: PassageID) {
        var edits: [(index: Int, clip: Clip)] = []
        for (at, clip) in tracks[index].clips.enumerated() where clip.range.overlaps(range) {
            var linked = clip
            linked.link = PassageLink(passage: passage, position: clip.start - range.lowerBound)
            edits.append((at, linked))
        }
        tracks[index].clips.replace(edits)
    }

    /// Takes the link off each clip of `passages`, on each track.
    private mutating func release(_ passages: Set<PassageID>) {
        for track in tracks.indices {
            var edits: [(index: Int, clip: Clip)] = []
            for (at, clip) in tracks[track].clips.enumerated() {
                guard let link = clip.link, passages.contains(link.passage) else { continue }
                var free = clip
                free.link = nil
                edits.append((at, free))
            }
            tracks[track].clips.replace(edits)
        }
    }

    /// The clips with a new ID for each one whose ID a clip before it has.
    fileprivate static func withOwnIDs(_ clips: [Clip], taken: inout Set<ClipID>) -> [Clip] {
        var used: Set<ClipID> = []
        var own: [Clip] = []
        for clip in clips {
            let isFree = used.insert(clip.id).inserted
            own.append(isFree ? clip : clip.copy(id: derivedID(of: clip.id, at: clip.start, taken: &taken)))
        }
        return own
    }

    private func freePassageID(_ id: PassageID) -> PassageID {
        let used = Set(passages.map(\.id))
        var (free, number) = (id, 2)
        while used.contains(free) {
            free = PassageID("\(id.rawValue)-\(number)")
            number += 1
        }
        return free
    }
}

/// A passage that a take joins, with its range and the start of its first clip before the take.
private struct JoinedPassage {
    let passage: Passage
    let range: PassageRange
    let start: Frames

    /// A reading that does not play, as the reading `number` over `span`: the audio that played before the passage, the
    /// reading, and the audio that played after it. The reading loses the frames that a neighbor covers, because they
    /// are not in `span`. With no other audio, it stays whole.
    func extended(
        _ reading: Reading, number: Int, to span: Range<Frames>, of track: Track, taken: inout Set<ClipID>
    ) -> Reading {
        let visible = range.visible
        var kept = Frames.zero..<reading.length
        if range.coveredAtStart < reading.length - range.coveredAtEnd {
            let uncovered = range.coveredAtStart..<(reading.length - range.coveredAtEnd)
            if reading.clips.contains(where: { $0.range.overlaps(uncovered) }) { kept = uncovered }
        }
        let start = visible.lowerBound - span.lowerBound
        let end = start + (kept.upperBound - kept.lowerBound)
        let clips =
            track.clips.parts(in: span.lowerBound..<visible.lowerBound, movedBy: .zero - span.lowerBound)
            + reading.clips.parts(in: kept, movedBy: start - kept.lowerBound)
            + track.clips.parts(in: visible.upperBound..<span.upperBound, movedBy: end - visible.upperBound)
        return Reading(
            number: number, clips: Session.withOwnIDs(clips, taken: &taken),
            in: .zero..<(end + (span.upperBound - visible.upperBound)))
    }
}

extension Sequence where Element == Clip {
    /// The parts of the clips in `range`, moved by `offset`.
    fileprivate func parts(in range: Range<Frames>, movedBy offset: Frames) -> [Clip] {
        guard !range.isEmpty else { return [] }
        return filter { $0.range.overlaps(range) }.map { clip in
            var part = clip.cut(to: clip.range.clamped(to: range), id: clip.id)
            part.start = part.start + offset
            return part
        }
    }
}
