/// What a swap of readings did, for the message to the user (decision 0090).
package struct ReadingUse: Hashable, Sendable {
    /// The frames of the reading that a neighbor covers at each end, so they do not play.
    package let coveredAtStart: Frames
    package let coveredAtEnd: Frames
    /// The move of the later audio of all tracks. Negative for a shorter reading.
    package let moved: Frames
}

extension Session {
    /// Plays the reading `number` of the passage in place of the one that plays (decision 0090). The list keeps
    /// the other reading as it is now, so a second swap gives it back. The later audio of all tracks moves by the
    /// length of the new reading minus the present length of the passage. A frame that a neighbor covers stays
    /// covered. Each edge gets the crossfade of `edgeCrossfade(after:in:)`. The reading that plays gives its unplaced
    /// frames back where no neighbor covers them now.
    ///
    /// `keepingTime` moves no audio, no marker, and no other passage: the reading plays from the start of the passage
    /// up to the next clip of the track, and a shorter reading leaves silence there.
    ///
    /// It refuses an unknown passage or reading, a passage with no range for a swap (`swapRange(of:)`), a reading
    /// with no audio in the visible range, and, when audio moves, another voice in the visible range
    /// (`otherVoice(in:besides:)`) or a point that a swap back would not put back. A throw changes nothing.
    @discardableResult
    package mutating func useReading(
        _ number: Int, of id: PassageID, keepingTime: Bool = false
    ) throws(SessionError) -> ReadingUse {
        let (at, listed) = try findReading(number, of: id)
        let passage = passages[at]
        let (track, range) = try swapPlace(of: id)
        let index = try trackIndex(track)
        let present = presentReading(of: passage, on: tracks[index], in: range)
        let reading = number == passage.playing ? present : listed
        let head = range.coveredAtStart
        var tail = range.coveredAtEnd
        if keepingTime {
            // The covered frames of now are for the length of the reading that plays.
            let next = tracks[index].clips.first { $0.start >= range.visible.upperBound }?.start
            tail = next.map { max(.zero, range.full.lowerBound + reading.length - $0) } ?? .zero
        }
        if number == passage.playing, head == passage.unplacedAtStart, tail == passage.unplacedAtEnd {
            return ReadingUse(coveredAtStart: head, coveredAtEnd: tail, moved: .zero)
        }
        // The covered frames can be more than the reading has.
        let shown = head < reading.length - tail ? reading.clips.parts(in: head..<(reading.length - tail)) : []
        guard !shown.isEmpty else { throw .readingRefused(id, .covered(number)) }
        let moved = keepingTime ? .zero : reading.length - range.length
        if moved != .zero {
            if let voice = otherVoice(in: range.visible, besides: [track]) {
                throw .readingRefused(id, .otherVoice(voice))
            }
            if let frame = pointToLose(after: range, movedBy: moved, on: track) {
                throw .readingRefused(id, .startWouldMove(frame))
            }
        }

        var copy = self
        copy.passages[at] = try passage.replacing(
            present, playing: number, unplacedAtStart: head, unplacedAtEnd: tail, files: files)
        copy.tracks[index].clips.remove(ids: Set(tracks[index].clips.filter { $0.link?.passage == id }.map(\.id)))
        // No clip is in the visible range now, so the other clips only move and none is cut. So each other passage
        // keeps its length, also one whose silent end is in the range behind a clip.
        try copy.changeLength(
            of: range.visible, by: moved, on: tracks.map(\.id), naming: [track], keeping: Set(passages.map(\.id)))

        let onTracks = copy.clipIDs
        var taken = copy.takenClipIDs
        var placed: [Clip] = []
        for part in shown {
            let start = range.full.lowerBound + part.start
            let isTaken = onTracks.contains(part.id)
            var clip = part.copy(id: isTaken ? Self.derivedID(of: part.id, at: start, taken: &taken) : part.id)
            clip.start = start
            clip.link = PassageLink(passage: id, position: part.start)
            try copy.check(clip, on: copy.tracks[index])
            placed.append(clip)
        }
        copy.tracks[index].clips.insert(sorted: placed)
        for edge in [placed[0].start, placed[placed.count - 1].end] {
            let lane = copy.tracks[index].clips
            guard let left = lane.firstIndex(where: { $0.end == edge }) else { continue }
            let length = copy.edgeCrossfade(after: left, in: lane)
            if length != .zero { try copy.setCrossfades(lanes: [index: [(index: left, length: length)]]) }
        }
        self = copy
        return ReadingUse(coveredAtStart: head, coveredAtEnd: tail, moved: moved)
    }

    /// The first track, not in `tracks` and no follow track, that has audio of its own in `range`: a clip, or the
    /// visible range of a passage, also where it is silent. A ripple of `range` would cut it. No ripple cuts the
    /// clips of a follow track (decision 0073).
    package func otherVoice(in range: Range<Frames>, besides tracks: Set<TrackID>) -> TrackID? {
        self.tracks.first { track in
            guard !tracks.contains(track.id), !track.isFollowTrack else { return false }
            return !track.clips.clips(overlapping: range).isEmpty
                || Set(track.clips.compactMap { $0.link?.passage }).contains {
                    passageRange($0, on: track.id)?.visible.overlaps(range) == true
                }
        }?.id
    }

    /// The first marker or clip start of a follow track that a swap of the passage at `range` on `track` moves, and
    /// that a swap back leaves at another frame. `move` is the move of the later audio, not 0.
    ///
    /// A shorter reading puts each point of the removed frames on one frame, and a later insert moves all points
    /// there. A point in the unplaced frames at the end is such a point of the swap before.
    func pointToLose(after range: PassageRange, movedBy move: Frames, on track: TrackID) -> Frames? {
        let end = range.visible.upperBound
        let lost = min(end + min(move, .zero), range.full.upperBound - range.listedAtEnd)..<end
        let starts = tracks.filter { $0.isFollowTrack && $0.id != track }.flatMap(\.clips).map(\.start)
        return (starts + markers.values.map(\.position)).filter(lost.contains).min()
    }

    /// Removes the reading `number` from the passage. Its files stay in the pool. When only the reading that
    /// plays is left and each frame of it is on the timeline, the passage goes, and its clips stay with no link. It
    /// refuses the reading that plays. A throw changes nothing.
    package mutating func removeReading(_ number: Int, of id: PassageID) throws(SessionError) {
        let passage = passages[try findReading(number, of: id).passage]
        guard number != passage.playing else { throw .readingRefused(id, .plays(number)) }
        let readings = passage.readings.filter { $0.number != number }
        var taken = takenClipIDs
        let hasListedFrames = tracks.contains { track in
            guard let range = passageRange(id, on: track.id) else { return false }
            return !listedClips(of: passage, on: track, in: range, taken: &taken).isEmpty
        }
        if readings.count > 1 || hasListedFrames {
            let smaller = try Passage(
                id: id, layout: passage.layout, playing: passage.playing, readings: readings,
                unplacedAtStart: passage.unplacedAtStart, unplacedAtEnd: passage.unplacedAtEnd, files: files)
            passages = passages.map { $0.id == id ? smaller : $0 }
            return
        }
        passages.removeAll { $0.id == id }
        for track in tracks.indices {
            var edits: [(index: Int, clip: Clip)] = []
            for (index, clip) in tracks[track].clips.enumerated() where clip.link?.passage == id {
                var free = clip
                free.link = nil
                edits.append((index, free))
            }
            tracks[track].clips.replace(edits)
        }
    }

    /// The reading that plays, as it is now: the linked clips on `track`, and the frames that only the list has.
    /// `range` is the range of the passage there.
    func presentReading(of passage: Passage, on track: Track, in range: PassageRange) -> Reading {
        var taken = takenClipIDs
        return Reading(
            number: passage.playing,
            clips: track.clips.filter { $0.link?.passage == passage.id }
                + listedClips(of: passage, on: track, in: range, taken: &taken), in: range.full)
    }

    /// The frames of the reading that plays that only the list has (`PassageRange.listedAtStart`), at their places
    /// on the timeline and in order. Those at the end stay at the end, also when the passage has another length
    /// now. `range` is the range of the passage on `track`, which has a linked clip.
    ///
    /// A gain edit changes only the clips on the timeline. So a listed clip gets the level of the linked clip
    /// next to it. A clip with the ID of a linked clip gets a new one, which goes into `taken`.
    func listedClips(
        of passage: Passage, on track: Track, in range: PassageRange, taken: inout Set<ClipID>
    ) -> [Clip] {
        let reading = passage.playingReading
        let linked = track.clips.filter { $0.link?.passage == passage.id }
        var used = Set(linked.map(\.id))
        func listed(_ frames: Range<Frames>, movedBy offset: Frames, beside neighbor: Clip) -> [Clip] {
            reading.clips.parts(in: frames).map { part in
                let start = part.start + offset
                var id = part.id
                if !used.insert(id).inserted {
                    id = Self.derivedID(of: id, at: start, taken: &taken)
                    used.insert(id)
                }
                var clip = leveled(part, as: neighbor).copy(id: id)
                clip.start = start
                return clip
            }
        }
        let before = listed(.zero..<range.listedAtStart, movedBy: range.full.lowerBound, beside: linked[0])
        let after = listed(
            (reading.length - range.listedAtEnd)..<reading.length,
            movedBy: range.full.upperBound - reading.length, beside: linked[linked.count - 1])
        return before + after
    }

    /// The clip with the level of `other`: the gain, the envelope, and the ride when both play one file. When
    /// their files only have one root, it gets the gain without the gains that the renders of `other` added
    /// (decision 0057), because the envelope and the ride are at the frames of a file. Else it stays.
    private func leveled(_ clip: Clip, as other: Clip) -> Clip {
        var leveled = clip
        if clip.file == other.file {
            (leveled.gain, leveled.envelope, leveled.ride) = (other.gain, other.envelope, other.ride)
        } else if root(of: clip.file).file == root(of: other.file).file {
            func added(_ file: FileID) -> Double { origins(ofFile: file).reduce(0) { $0 + $1.addedGain.dB } }
            leveled.gain = Gain(clamping: other.gain.dB - added(other.file) + added(clip.file))!
        }
        return leveled
    }

    private func findReading(_ number: Int, of id: PassageID) throws(SessionError) -> (passage: Int, reading: Reading) {
        guard let index = passages.firstIndex(where: { $0.id == id }) else { throw .unknownPassage(id) }
        guard let reading = passages[index].readings.first(where: { $0.number == number }) else {
            throw .readingRefused(id, .noReading(number))
        }
        return (index, reading)
    }

    /// `swapRange(of:)` with the refusals of an edit. A passage with no clip goes at the end of its edit, so it is
    /// an unknown passage.
    private func swapPlace(of id: PassageID) throws(SessionError) -> (track: TrackID, range: PassageRange) {
        do throws(PassageRange.Refusal) {
            return try swapRange(of: id)
        } catch {
            switch error {
            case .noClip: throw .unknownPassage(id)
            case .twoTracks: throw .readingRefused(id, .twoTracks)
            case .foreignClip(let clip): throw .readingRefused(id, .foreignClip(clip))
            }
        }
    }
}

extension Reading {
    /// The clips of the timeline as a reading over `range`. No clip has a link, or a crossfade at an edge of the
    /// reading.
    init(number: Int, clips: [Clip], in range: Range<Frames>) {
        let placed = clips.map { clip in
            var clip = clip
            clip.start = clip.start - range.lowerBound
            clip.link = nil
            return clip
        }
        // The lane drops each crossfade with no partner in the reading.
        var lane = ClipLane()
        lane.insert(sorted: placed.sorted { $0.start < $1.start })
        self.init(number: number, length: range.upperBound - range.lowerBound, clips: Array(lane))
    }
}

extension Sequence<Clip> {
    /// The parts of the clips in `range`, at their places.
    func parts(in range: Range<Frames>) -> [Clip] {
        filter { $0.range.overlaps(range) }.map { $0.cut(to: $0.range.clamped(to: range), id: $0.id) }
    }
}
