extension Session {
    /// Keeps the audio that a take over a range replaced on `track`, as a reading of a passage (decision 0090). The
    /// session has the clips of the take, and `before` is the session without them. The take replaced `range` of
    /// `before`, and the later audio moved by `move`.
    ///
    /// The take is the new reading, and it plays. Each passage that the take joins (`joinedPassages(of:over:on:)`) goes
    /// into the earliest one, and each older reading grows to the full range with the audio that played around its
    /// runs. With none, the take makes a passage with the first free ID of `id`, `id`-2, and so on. A take over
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

    /// The passages that a take over `range` of `track` joins, the earliest first, and the range of them all. A run joins
    /// when it shares a frame with the joined range, which then grows to it. So a part that another clip separates from
    /// the take stays out, with the audio between.
    ///
    /// Only a passage that `present` has as it is here can join. So a passage with parts on two armed tracks goes with
    /// the first one.
    private func joinedPassages(
        of present: [Passage], over range: Range<Frames>, on track: Track
    ) -> (joined: [JoinedPassage], span: Range<Frames>) {
        var rest = passages.filter(present.contains).flatMap { runs(of: $0, on: track) }
        var (joined, span): ([PassageID: JoinedPassage], Range<Frames>) = ([:], range)
        while let next = rest.firstIndex(where: { $0.visible.overlaps(span) }) {
            let run = rest.remove(at: next)
            span = span.union(run.visible)
            joined[run.passage.id] = joined[run.passage.id].map { $0.union(run) } ?? run
        }
        return (joined.values.sorted { $0.start < $1.start }, span)
    }

    /// The runs of the passage on `track`, in order: each row of its clips with no other clip between them.
    private func runs(of passage: Passage, on track: Track) -> [JoinedPassage] {
        guard let range = passageRange(passage.id, on: track.id) else { return [] }
        let lane = track.clips
        var rows: [ClosedRange<Int>] = []
        for index in lane.indices where lane[index].link?.passage == passage.id {
            if let last = rows.last, last.upperBound == index - 1 {
                rows[rows.count - 1] = last.lowerBound...index
            } else {
                rows.append(index...index)
            }
        }
        return rows.enumerated().map { at, row in
            let (isFirst, isLast) = (at == 0, at == rows.count - 1)
            let first = lane[row.lowerBound]
            let start = isFirst ? range.visible.lowerBound : first.start
            let end = isLast ? range.visible.upperBound : lane[row.upperBound].end
            return JoinedPassage(
                passage: passage, range: range, visible: start..<end,
                coveredAtStart: isFirst ? range.coveredAtStart : .zero,
                coveredAtEnd: isLast ? range.coveredAtEnd : .zero, start: first.start)
        }
    }

    /// The frames of the reading that plays that the last swap did not place and that no neighbor covers now, at
    /// their places on the timeline. They are silent there.
    private func unplacedClips(of joined: JoinedPassage, on track: Track, taken: inout Set<ClipID>) -> [Clip] {
        listedClips(of: joined.passage, on: track, in: joined.range, taken: &taken)
            .parts(in: joined.visible, movedBy: .zero)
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

/// The runs of a passage that a take joins, before the take.
private struct JoinedPassage {
    let passage: Passage
    /// The range of the passage, also with the runs that do not join.
    let range: PassageRange
    /// From the first run to the last one, with the silence at an end of the passage and no frame under a neighbor.
    let visible: Range<Frames>
    /// The frames under a neighbor. They are 0 at a run that has no end of the passage: no neighbor covers a part of an
    /// older reading there.
    let coveredAtStart: Frames
    let coveredAtEnd: Frames
    /// The start of the first clip.
    let start: Frames

    func union(_ run: JoinedPassage) -> JoinedPassage {
        JoinedPassage(
            passage: passage, range: range, visible: visible.union(run.visible),
            coveredAtStart: max(coveredAtStart, run.coveredAtStart), coveredAtEnd: max(coveredAtEnd, run.coveredAtEnd),
            start: min(start, run.start))
    }

    /// A reading that does not play, as the reading `number` over `span`: the audio that played before the runs, the
    /// reading, and the audio that played after them. The reading loses the frames that a neighbor covers, because they
    /// are not in `span`. With no other audio, it stays whole.
    func extended(
        _ reading: Reading, number: Int, to span: Range<Frames>, of track: Track, taken: inout Set<ClipID>
    ) -> Reading {
        var kept = Frames.zero..<reading.length
        if coveredAtStart < reading.length - coveredAtEnd {
            let uncovered = coveredAtStart..<(reading.length - coveredAtEnd)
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

extension Range<Frames> {
    /// The smallest range that holds both.
    fileprivate func union(_ other: Self) -> Self {
        Swift.min(lowerBound, other.lowerBound)..<Swift.max(upperBound, other.upperBound)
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
