/// What a swap of readings did, for the message to the user (decision 0090).
package struct ReadingUse: Hashable, Sendable {
    /// The frames of the passage that a neighbor covers at each end, so the reading does not play there.
    package let coveredAtStart: Frames
    package let coveredAtEnd: Frames
    /// The move of the later audio of all tracks. Negative for a shorter reading.
    package let moved: Frames
}

extension Session {
    /// Plays the reading `number` of the passage in place of the one that plays (decision 0090). The list keeps
    /// the other reading as it is now, so a second swap gives it back. The later audio of all tracks moves by the
    /// length of the new reading minus the present length of the passage. A frame that a neighbor covers stays
    /// covered. Each edge gets the crossfade of `edgeCrossfade(after:in:)`. The reading that plays changes nothing.
    ///
    /// It refuses an unknown passage or reading, a passage with no range for a swap (`swapRange(of:)`), a reading
    /// with no audio in the visible range, and, when audio moves, a clip of another track in the visible range. A
    /// follow track is no reason to refuse: no ripple cuts its clips (decision 0073). A throw changes nothing.
    @discardableResult
    package mutating func useReading(_ number: Int, of id: PassageID) throws(SessionError) -> ReadingUse {
        let (at, reading) = try findReading(number, of: id)
        let passage = passages[at]
        let (track, range) = try swapPlace(of: id)
        let (head, tail) = (range.coveredAtStart, range.coveredAtEnd)
        if number == passage.playing { return ReadingUse(coveredAtStart: head, coveredAtEnd: tail, moved: .zero) }
        // The covered frames can be more than the reading has.
        let shown = head < reading.length - tail ? reading.parts(in: head..<(reading.length - tail)) : []
        guard !shown.isEmpty else { throw .readingRefused(id, .covered(number)) }
        let moved = reading.length - range.length
        if moved != .zero,
            let voice = tracks.first(where: {
                $0.id != track && !$0.isFollowTrack && !$0.clips.clips(overlapping: range.visible).isEmpty
            })
        {
            throw .readingRefused(id, .otherVoice(voice.id))
        }

        var copy = self
        let index = try trackIndex(track)
        let present = presentReading(of: passage, on: tracks[index], in: range)
        copy.passages[at] = try passage.replacing(
            present, playing: number, unplacedAtStart: head, unplacedAtEnd: tail, files: files)
        copy.tracks[index].clips.remove(ids: Set(tracks[index].clips.filter { $0.link?.passage == id }.map(\.id)))
        // The visible range is empty on this track now, so its other clips move and none is cut.
        // The passages beside this one keep their places, so a swap back gives them back as they were.
        try copy.changeLength(
            of: range.visible, by: moved, on: tracks.map(\.id), naming: [track],
            keeping: Set(tracks[index].clips.compactMap { $0.link?.passage }))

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

    /// Removes the reading `number` from the passage. Its files stay in the pool. When only the reading that
    /// plays is left, the passage goes, and its clips stay with no link. It refuses the reading that plays. A
    /// throw changes nothing.
    package mutating func removeReading(_ number: Int, of id: PassageID) throws(SessionError) {
        let passage = passages[try findReading(number, of: id).passage]
        guard number != passage.playing else { throw .readingRefused(id, .plays(number)) }
        let readings = passage.readings.filter { $0.number != number }
        if readings.count > 1 {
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
            reading.parts(in: frames).map { part in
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

    /// The parts of the clips in `range`, at their places in the reading.
    fileprivate func parts(in range: Range<Frames>) -> [Clip] {
        clips.filter { $0.range.overlaps(range) }.map { $0.cut(to: $0.range.clamped(to: range), id: $0.id) }
    }
}
