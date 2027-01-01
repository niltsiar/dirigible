extension Session {
    /// Keeps the audio that a take over a range replaced on `track`, as a reading of a passage (decision 0090). The
    /// session has the clips of the take, and `before` is the session without them. The take replaced `range` of
    /// `before`, and the later audio moved by `move`.
    ///
    /// The take is the new reading, and it plays. A passage that shares a visible frame with `range` gets it, and
    /// each older reading grows to the full range with the audio that played around the passage. Else the take makes
    /// a new passage with the first free ID of `id`, `id`-2, and so on. A take over silence makes none. No sound of
    /// the timeline changes. A throw changes nothing.
    package mutating func storeReading(
        of before: Session, replaced range: Range<Frames>, movedBy move: Frames, on track: TrackID, id: PassageID
    ) throws(SessionError) {
        let index = try trackIndex(track)
        let old = before.tracks[try before.trackIndex(track)]
        // A passage with parts on two armed tracks goes with the first one. Then the other one does not find it here.
        let joined = before.joinedPassage(of: passages, over: range, on: old)
        let ranges = [range] + (joined.map { [$0.range.visible] } ?? [])
        let span = ranges.map(\.lowerBound).min()!..<ranges.map(\.upperBound).max()!
        var taken = takenClipIDs.union(before.takenClipIDs)

        var replaced = old.clips.parts(in: span, movedBy: .zero)
        if let joined { replaced += before.unplacedClips(of: joined, on: old, taken: &taken) }
        guard !replaced.isEmpty else { return }

        var copy = self
        let present = span.lowerBound..<(span.upperBound + move)
        for frame in [present.lowerBound, present.upperBound] {
            guard let cut = copy.tracks[index].clips.index(cutting: frame) else { continue }
            let right = Self.derivedID(of: copy.tracks[index].clips[cut].id, at: frame, taken: &taken)
            copy.tracks[index].clips.split(at: cut, frame: frame, rightID: right)
        }

        var readings: [Reading] = []
        if let joined {
            for reading in joined.passage.readings where reading.number != joined.passage.playing {
                readings.append(joined.extended(reading, to: span, of: old, taken: &taken))
            }
        }
        readings.append(
            Reading(
                number: joined?.passage.playing ?? 1, clips: Self.withOwnIDs(replaced, taken: &taken), in: span))
        let playing = (joined?.passage.readings.map(\.number).max() ?? 1) + 1
        readings.append(
            Reading(
                number: playing, clips: copy.tracks[index].clips.parts(in: present, movedBy: .zero), in: present))
        let passage = try Passage(
            id: joined?.passage.id ?? freePassageID(id), layout: old.layout, playing: playing,
            readings: readings.sorted { $0.number < $1.number }, files: files)

        copy.link(present, of: index, to: passage.id, releasing: joined.map { [$0.passage.id] } ?? [])
        if joined == nil {
            copy.passages.append(passage)
        } else {
            copy.passages = copy.passages.map { $0.id == passage.id ? passage : $0 }
        }
        self = copy
    }

    /// The passage of `present` that shares a visible frame with `range` on `track`. This session has it as it was
    /// before the take.
    private func joinedPassage(of present: [Passage], over range: Range<Frames>, on track: Track) -> JoinedPassage? {
        for passage in passages where present.contains(passage) {
            if let own = passageRange(passage.id, on: track.id), own.visible.overlaps(range) {
                return JoinedPassage(passage: passage, range: own)
            }
        }
        return nil
    }

    /// The frames of the reading that plays that the last swap did not place and that no neighbor covers now, at
    /// their places on the timeline. They are silent there.
    private func unplacedClips(of joined: JoinedPassage, on track: Track, taken: inout Set<ClipID>) -> [Clip] {
        listedClips(of: joined.passage, on: track, in: joined.range, taken: &taken)
            .parts(in: joined.range.visible, movedBy: .zero)
    }

    /// Gives each clip of the track at `index` that is in `range` its place there as its link. Each other clip of a
    /// passage of `releasing` loses its link, also on another track.
    private mutating func link(
        _ range: Range<Frames>, of index: Int, to passage: PassageID, releasing released: Set<PassageID>
    ) {
        for track in tracks.indices {
            var edits: [(index: Int, clip: Clip)] = []
            for (at, clip) in tracks[track].clips.enumerated() {
                var edited = clip
                if track == index, clip.range.overlaps(range) {
                    edited.link = PassageLink(passage: passage, position: clip.start - range.lowerBound)
                } else if let link = clip.link, released.contains(link.passage) {
                    edited.link = nil
                }
                if edited != clip { edits.append((at, edited)) }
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

/// A passage that gets a new reading, and its range before the take.
private struct JoinedPassage {
    let passage: Passage
    let range: PassageRange

    /// A reading that does not play, over `span`: the audio that played before the passage, the reading, and the audio
    /// that played after it. The reading loses the frames that a neighbor covers, because they are not in `span`. With
    /// no other audio, it stays whole.
    func extended(_ reading: Reading, to span: Range<Frames>, of track: Track, taken: inout Set<ClipID>) -> Reading {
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
            number: reading.number, clips: Session.withOwnIDs(clips, taken: &taken),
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
