import Foundation

extension Session {
    public func clip(_ id: ClipID) -> (clip: Clip, track: TrackID)? {
        for track in tracks {
            if let clip = track.clips.first(where: { $0.id == id }) { return (clip, track.id) }
        }
        return nil
    }

    /// Places the clip and overwrites the clips under it: they are trimmed, split, or removed.
    /// Placing a clip that is already there changes nothing.
    public mutating func place(_ clip: Clip, on track: TrackID) throws(SessionError) {
        let index = try trackIndex(track)
        if tracks[index].clips.contains(clip) { return }
        try Self.checkText(clip.id.rawValue)
        try check(clip, on: tracks[index])
        if self.clip(clip.id) != nil { throw .duplicateID(clip.id.rawValue) }
        var taken = takenClipIDs.union([clip.id])
        tracks[index].clips.overwrite(with: clip) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
    }

    /// Removes the frames in `range` from each track of `tracks` and leaves a gap. An unknown
    /// track throws before a change. The tracks clear in order, each with the IDs of the session
    /// at its turn, so an ID that an earlier track frees is free again.
    public mutating func clear(_ range: Range<Frames>, on tracks: [TrackID]) throws(SessionError) {
        for index in try trackIndices(tracks) {
            var taken = takenClipIDs
            self.tracks[index].clips.clear([range]) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
        }
    }

    /// Splits the clip at `frame` and returns the ID of the right part. The default ID is the
    /// first free one of "<id>@<frame>", "<id>@<frame>-2", "<id>@<frame>-3", and so on.
    @discardableResult
    public mutating func split(_ id: ClipID, at frame: Frames, rightID: ClipID? = nil) throws(SessionError) -> ClipID {
        let (track, index) = try position(of: id)
        guard tracks[track].clips.index(cutting: frame) == index else { throw .frameOutsideClip(id, frame) }
        var taken = takenClipIDs
        let right = rightID ?? Self.derivedID(of: id, at: frame, taken: &taken)
        try Self.checkText(right.rawValue)
        if self.clip(right) != nil { throw .duplicateID(right.rawValue) }
        tracks[track].clips.split(at: index, frame: frame, rightID: right)
        return right
    }

    /// Removes the clips and leaves gaps (decision 0038). A broken crossfade join loses its
    /// crossfade (decision 0036). An unknown ID throws, and a throw changes nothing.
    public mutating func removeClips(_ ids: [ClipID]) throws(SessionError) {
        // One pass over the lanes: a check of each ID with `clip(_:)` scans every lane per ID.
        let removed = Set(ids)
        let present = Set(tracks.lazy.flatMap(\.clips).map(\.id).filter(removed.contains))
        if let missing = ids.first(where: { !present.contains($0) }) { throw .unknownClip(missing) }
        for index in tracks.indices where tracks[index].clips.contains(where: { removed.contains($0.id) }) {
            tracks[index].clips.remove(ids: removed)
        }
    }

    /// Moves the clip to `start` on `track`. The mode says what happens to the clips under it there
    /// (decision 0020): `.overwrite` trims, splits, or removes them (decision 0003), `.noOverlap`
    /// throws `.overlap` and changes nothing, and `.crossfade` overwrites and crossfades each join
    /// with a covered clip (decision 0036). A move to the same track and start changes nothing, so it
    /// keeps the crossfades.
    public mutating func move(_ id: ClipID, to track: TrackID, start: Frames, mode: OverlapMode = .overwrite)
        throws(SessionError)
    {
        let (source, index) = try position(of: id)
        if tracks[source].id == track, tracks[source].clips[index].start == start { return }
        var moved = tracks[source].clips[index]
        moved.start = start
        var copy = self
        copy.tracks[source].clips.remove(at: index)
        let target = try copy.trackIndex(track)
        var covers: [ClipID: (head: Frames, tail: Frames)] = [:]
        if mode != .overwrite {
            try copy.check(moved, on: copy.tracks[target])
            if mode == .noOverlap, let covered = copy.tracks[target].clips.clips(overlapping: moved.range).first {
                throw .overlap(id, covered.id)
            }
            if mode == .crossfade { covers = copy.dropCovers([moved], in: copy.tracks[target].clips) }
        }
        try copy.place(moved, on: track)
        if mode == .crossfade { try copy.crossfadeDrops(covers, on: target, moving: [id]) }
        self = copy
    }

    /// Gives the clip a new timeline range. The file offset and the position in a passage (decision
    /// 0090) follow the start. The clip does not grow into a neighbor. The fade of the edge that does
    /// not move stays; the other fade yields (decision 0035). When both edges move, the fade-in stays.
    /// The crossfade of an edge that does not move stays, and the fades yield to its half (decision
    /// 0036). A range that passes a neighbor ends in a gap: the clip moves to its sorted place and has
    /// no crossfade.
    public mutating func trim(_ id: ClipID, to range: Range<Frames>) throws(SessionError) {
        let (track, index) = try position(of: id)
        let clip = tracks[track].clips[index]
        guard range.lowerBound.isInRange else { throw .frameOutOfRange }
        let offset = clip.offset + (range.lowerBound - clip.start)
        guard offset >= .zero else { throw .clipOutsideFile(id) }
        let kept: Fades.Edge = range.lowerBound != clip.start && range.upperBound == clip.end ? .end : .start
        var trimmed = clip
        trimmed.start = range.lowerBound
        trimmed.offset = offset
        trimmed.length = range.upperBound - range.lowerBound
        trimmed.link = clip.link?.moved(by: range.lowerBound - clip.start)
        trimmed.crossfades = .kept(edgesOf: clip, in: range)
        // `fitting` reads the new length and the new crossfades.
        trimmed.fades = trimmed.fitting(clip.fades, keeping: kept)
        try check(trimmed, on: tracks[track])
        if let neighbor = tracks[track].clips.clips(overlapping: trimmed.range).first(where: { $0.id != id }) {
            throw .overlap(id, neighbor.id)
        }
        let staysBetweenNeighbors =
            (index == tracks[track].clips.startIndex || tracks[track].clips[index - 1].end <= trimmed.start)
            && (index + 1 == tracks[track].clips.endIndex || trimmed.end <= tracks[track].clips[index + 1].start)
        if staysBetweenNeighbors {
            tracks[track].clips.replace(at: index, with: trimmed)
        } else {
            tracks[track].clips.remove(at: index)
            tracks[track].clips.insert(sorted: [trimmed])
        }
    }

    public mutating func setGain(_ gain: Gain, clip id: ClipID) throws(SessionError) {
        let (track, index) = try position(of: id)
        var clip = tracks[track].clips[index]
        clip.gain = gain
        tracks[track].clips.replace(at: index, with: clip)
    }

    /// Sets the gain of each clip in one pass over the lanes. An unknown ID throws `.unknownClip`.
    /// A throw changes nothing.
    public mutating func setGains(_ gains: [ClipID: Gain]) throws(SessionError) {
        var lanes = tracks
        var found = 0
        for track in lanes.indices {
            for index in lanes[track].clips.indices {
                guard let new = gains[lanes[track].clips[index].id] else { continue }
                var clip = lanes[track].clips[index]
                clip.gain = new
                lanes[track].clips.replace(at: index, with: clip)
                found += 1
            }
        }
        if found < gains.count, let missing = gains.keys.sorted().first(where: { clip($0) == nil }) {
            throw .unknownClip(missing)
        }
        tracks = lanes
    }

    /// Sets the fades of each clip in one pass over the lanes (decision 0035). Each clip passes
    /// `check`. An unknown ID throws `.unknownClip`. A throw changes nothing.
    public mutating func setFades(_ fades: [ClipID: Fades]) throws(SessionError) {
        var edits: [Int: [(index: Int, fades: Fades)]] = [:]
        var found = 0
        // The scan stops at the last clip of the map, so a small map on an early track is quick.
        for track in tracks.indices where found < fades.count {
            for (index, clip) in tracks[track].clips.enumerated() {
                guard let new = fades[clip.id] else { continue }
                edits[track, default: []].append((index, new))
                found += 1
                if found == fades.count { break }
            }
        }
        var copy = self
        try copy.setFades(lanes: edits)
        if found < fades.count, let missing = fades.keys.sorted().first(where: { clip($0) == nil }) {
            throw .unknownClip(missing)
        }
        self = copy
    }

    /// `setFades(_:)` by lane, with no clip ID lookup (Command-F, bench B2): the key is the index
    /// of a track, and each value lists the clips by their index in its lane, in index order.
    package mutating func setFades(lanes edits: [Int: [(index: Int, fades: Fades)]]) throws(SessionError) {
        var lanes = tracks
        for track in edits.keys.sorted() {
            for (index, fades) in edits[track] ?? [] {
                var clip = lanes[track].clips[index]
                clip.fades = fades
                try check(clip, on: lanes[track])
                lanes[track].clips.replace(at: index, with: clip)
            }
        }
        tracks = lanes
    }

    /// Sets the clips of a track from a file: checks each clip and refuses two clips that overlap.
    mutating func setClips(_ clips: [Clip], on track: TrackID) throws(SessionError) {
        let index = try trackIndex(track)
        var taken = clipIDs
        for clip in clips {
            try Self.checkText(clip.id.rawValue)
            try check(clip, on: tracks[index])
            guard taken.insert(clip.id).inserted else { throw .duplicateID(clip.id.rawValue) }
        }
        tracks[index].clips = try ClipLane(validating: clips)
    }

    /// Checks the clip against its file and its track. A negative offset starts outside the file and
    /// throws `.clipOutsideFile`. The comparisons cannot overflow:
    /// the start is in `0...Frames.limit`, and the length is not more than the file length. Each
    /// crossfade half has media handle in the file (decision 0036). No gain point is after the end of
    /// the file (decision 0060), and no ride point. `ClipLane` checks the pairing.
    func check(_ clip: Clip, on track: Track) throws(SessionError) {
        try Self.check(
            clip, layout: track.layout, files: files, mismatch: .layoutMismatch(track.id, .file(clip.file)))
    }

    /// `check(_:on:)` with the pool as an argument. It throws `mismatch` for a file with another layout.
    static func check(
        _ clip: Clip, layout: ChannelLayout, files: [FileID: AudioFile], mismatch: SessionError
    ) throws(SessionError) {
        guard clip.start.isInRange else { throw .frameOutOfRange }
        guard clip.offset >= .zero else { throw .clipOutsideFile(clip.id) }
        guard let file = files[clip.file] else { throw .unknownFile(clip.file) }
        guard file.layout == layout else { throw mismatch }
        guard clip.length > .zero, clip.length <= file.length - clip.offset,
            clip.envelope.points.last.map({ $0.frame <= file.length }) ?? true,
            clip.ride.points.last.map({ $0.frame <= file.length }) ?? true
        else { throw .clipOutsideFile(clip.id) }
        let (before, after) = (clip.crossfades.start.half, clip.crossfades.end.half)
        guard (before == .zero || clip.fades.fadeIn == .zero) && (after == .zero || clip.fades.fadeOut == .zero) else {
            throw .fadeAtCrossfade(clip.id)
        }
        guard before <= clip.offset else { throw .crossfadeOutsideFile(clip.id, needed: before) }
        guard clip.offset + clip.length + after <= file.length else {
            throw .crossfadeOutsideFile(clip.id, needed: after)
        }
        guard clip.reach(.start) + clip.reach(.end) <= clip.length else {
            throw .fadeOutsideClip(clip.id, length: clip.length)
        }
    }

    func position(of id: ClipID) throws(SessionError) -> (track: Int, index: Int) {
        for (track, lane) in tracks.map(\.clips).enumerated() {
            if let index = lane.firstIndex(where: { $0.id == id }) { return (track, index) }
        }
        throw .unknownClip(id)
    }

    /// The IDs of the clips of the tracks.
    var clipIDs: Set<ClipID> {
        Set(tracks.flatMap { $0.clips.map(\.id) })
    }

    /// `clipIDs` and the IDs of the clips of the readings (decision 0090). An edit that makes an ID starts
    /// from it, so no new clip has the ID of a clip that a swap can bring back. The name of a new clip file and
    /// the number of a new take avoid it too, because each one becomes a clip ID.
    package var takenClipIDs: Set<ClipID> {
        clipIDs.union(passages.lazy.flatMap(\.readings).flatMap(\.clips).map(\.id))
    }

    /// The first free ID of "<id>@<frame>", "<id>@<frame>-2", and so on. It goes into `taken`, so
    /// the next call of one edit does not take it again.
    static func derivedID(of id: ClipID, at frame: Frames, taken: inout Set<ClipID>) -> ClipID {
        let base = "\(id.rawValue)@\(frame.count)"
        var candidate = ClipID(base)
        var number = 2
        while taken.contains(candidate) {
            candidate = ClipID("\(base)-\(number)")
            number += 1
        }
        taken.insert(candidate)
        return candidate
    }
}
