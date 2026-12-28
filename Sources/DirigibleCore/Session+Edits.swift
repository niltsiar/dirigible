import Foundation

/// A copy of timeline material: the parts of the clips in one range on some tracks, or the whole
/// clips of a clip set. Only `Session.excerpt` makes one, so each lane is sorted, has no overlap,
/// and has clip starts relative to the excerpt start. It carries the pool record of each file that
/// its clips name and the rate of its frames, so a paste can tell a file of another pool (decision
/// 0042).
public struct Excerpt: Hashable, Sendable {
    /// The clear rule of a paste.
    public enum Kind: Hashable, Sendable {
        /// The paste clears the whole block on each target track (decision 0018).
        case range
        /// The paste clears only the frames under each pasted clip (decision 0038).
        case clips
    }

    public struct Lane: Hashable, Sendable {
        public let source: TrackID
        /// The name and the layout of the source track, for a paste that makes new tracks.
        public let name: String
        public let layout: ChannelLayout
        public internal(set) var clips: [Clip]
    }

    public let kind: Kind
    public let length: Frames
    public internal(set) var lanes: [Lane]
    /// The session rate of the frames.
    public let sampleRate: Int
    /// The pool record of each file that a clip names, and no other.
    public internal(set) var files: [FileID: AudioFile]
    /// The markers of a Cut that lists every track, with frames from the excerpt start (`Session.cut`).
    /// Empty for a Copy, a bin item, and a fill.
    package var markers: [Marker] = []
    /// The transcripts of the source with the words of `files` only, so a paste into another
    /// package brings them (decision 0055).
    var transcripts: [TranscriptID: Transcript] = [:]
    /// True after `mapped`: only a paste from another package adds words, so a paste in one
    /// package never brings back words that an undo or a re-import removed (decision 0055).
    var pastesWords = false

    init(
        kind: Kind, length: Frames, lanes: [Lane], sampleRate: Int, pool: [FileID: AudioFile],
        transcripts: [TranscriptID: Transcript] = [:]
    ) {
        self.kind = kind
        self.length = length
        self.lanes = lanes
        self.sampleRate = sampleRate
        let named = Set(lanes.flatMap { $0.clips.map(\.file) })
        files = pool.filter { named.contains($0.key) }
        self.transcripts = transcripts.compactMapValues { transcript in
            var kept = transcript
            kept.words = transcript.words?.filter { named.contains($0.key) }
            return kept.words?.isEmpty == false ? kept : nil
        }
    }

    /// The excerpt with each clip file replaced by the ID of its record in `records`, and those
    /// records as `files` (decision 0042). Every other clip field stays. Each marker gets a new ID, so
    /// it finds no flag in a copy of the source package. A clip file with no record throws
    /// `.unknownFile`.
    public func mapped(to records: [FileID: AudioFile]) throws(SessionError) -> Excerpt {
        var mapped = self
        var used: [FileID: AudioFile] = [:]
        for lane in mapped.lanes.indices {
            for index in mapped.lanes[lane].clips.indices {
                let file = mapped.lanes[lane].clips[index].file
                guard let record = records[file] else { throw .unknownFile(file) }
                mapped.lanes[lane].clips[index].file = record.id
                used[record.id] = record
            }
        }
        mapped.files = used
        mapped.markers = markers.map { $0.copy() }
        mapped.pastesWords = true
        mapped.transcripts = transcripts.mapValues { transcript in
            var moved = transcript
            moved.words = transcript.words.map { words in
                Dictionary(
                    words.compactMap { file, anchors in records[file].map { ($0.id, anchors) } },
                    uniquingKeysWith: { first, _ in first })
            }
            return moved
        }
        return mapped
    }
}

/// The edits of many clips (decision 0018). Each edit uses one set of taken clip IDs, so its cost
/// grows with the clip count, not with its square.
extension Session {
    /// The parts of the clips in `range` on each track, in the order of `tracks`. The edge clips
    /// are cut and keep their IDs.
    public func excerpt(of range: Range<Frames>, on tracks: [TrackID]) throws(SessionError) -> Excerpt {
        guard range.lowerBound.isInRange, range.upperBound.isInRange else { throw .frameOutOfRange }
        var lanes: [Excerpt.Lane] = []
        for id in tracks {
            let track = self.tracks[try trackIndex(id)]
            let clips = track.clips.clips(overlapping: range).map { clip in
                var part = clip.cut(
                    to: max(clip.start, range.lowerBound)..<min(clip.end, range.upperBound), id: clip.id)
                part.start = part.start - range.lowerBound
                return part
            }
            lanes.append(Excerpt.Lane(source: id, name: track.name, layout: track.layout, clips: clips))
        }
        return Excerpt(
            kind: .range, length: range.upperBound - range.lowerBound, lanes: lanes, sampleRate: sampleRate,
            pool: files, transcripts: transcripts(copiedFor: Set(lanes.flatMap { $0.clips.map(\.file) })))
    }

    /// The whole clips of a clip set (decision 0038). The starts are relative to the first start,
    /// and the length goes to the last end. One lane for each track from the first to the last
    /// track with a listed clip, in session order: a track between them gives an empty lane. An
    /// unknown ID throws. An empty list gives no lane and length 0.
    public func excerpt(of clips: [ClipID]) throws(SessionError) -> Excerpt {
        try clipSetExcerpt(clips).excerpt
    }

    /// The excerpt of `excerpt(of:)` and the last end of the clips, where Duplicate pastes. The end
    /// is 0 for an empty excerpt.
    private func clipSetExcerpt(_ clips: [ClipID]) throws(SessionError) -> (excerpt: Excerpt, end: Frames) {
        // One pass over the lanes: a check of each ID with `clip(_:)` scans every lane per ID.
        let wanted = Set(clips)
        let picked = tracks.map { $0.clips.filter { wanted.contains($0.id) } }
        let present = Set(picked.joined().map(\.id))
        if let missing = clips.first(where: { !present.contains($0) }) { throw .unknownClip(missing) }
        guard let first = picked.firstIndex(where: { !$0.isEmpty }),
            let last = picked.lastIndex(where: { !$0.isEmpty }),
            let start = picked.compactMap(\.first?.start).min(), let end = picked.compactMap(\.last?.end).max()
        else { return (Excerpt(kind: .clips, length: .zero, lanes: [], sampleRate: sampleRate, pool: [:]), .zero) }
        let lanes = (first...last).map { index in
            Excerpt.Lane(
                source: tracks[index].id, name: tracks[index].name, layout: tracks[index].layout,
                clips: picked[index].map { clip in
                    var clip = clip
                    clip.start = clip.start - start
                    return clip
                })
        }
        let excerpt = Excerpt(
            kind: .clips, length: end - start, lanes: lanes, sampleRate: sampleRate, pool: files,
            transcripts: transcripts(copiedFor: Set(lanes.flatMap { $0.clips.map(\.file) })))
        return (excerpt, end)
    }

    /// Lane i goes to `tracks[i]`. A range excerpt clears the whole block `start..<start + length`
    /// on the track, also under a gap of the excerpt; a clip set excerpt clears only the frames
    /// under each pasted clip. Then the paste adds the lane clips. A pasted clip gets
    /// the first free ID of "<source id>@<start>"; the right part of a cut clip gets
    /// "<id>@<end of the cleared range>": the block end, or the end of the pasted clip. Returns
    /// the pasted IDs, lane by lane. A clip whose file record differs from the record of its ID here
    /// throws `.foreignFile` (decision 0042). After `Excerpt.mapped`, the transcript words of the
    /// excerpt come in a new transcript of each source transcript (decision 0055). The markers of a Cut
    /// go to their places in the block (`placeMarkers`), and an older chapter there changes only when no
    /// clip of another track stays in the block. A throw changes nothing.
    @discardableResult
    public mutating func paste(_ excerpt: Excerpt, at start: Frames, on tracks: [TrackID]) throws(SessionError)
        -> [ClipID]
    {
        var copy = self
        let pasted = try copy.pasteClips(excerpt, at: start, on: tracks)
        let block = start..<(start + excerpt.length)
        // A clip that stays in the block keeps its chapter. A block with no clip has none to keep.
        let replacesAudio = self.tracks.allSatisfy {
            tracks.contains($0.id) || $0.clips.clips(overlapping: block).isEmpty
        }
        try copy.placeMarkers(
            of: excerpt, at: start, chapterAfter: chapter(ofAudioAt: block.upperBound), replacesAudio: replacesAudio)
        self = copy
        return pasted
    }

    /// The part of `paste` before the markers: the checks, the clips, and the words. A throw changes
    /// nothing.
    mutating func pasteClips(_ excerpt: Excerpt, at start: Frames, on tracks: [TrackID]) throws(SessionError)
        -> [ClipID]
    {
        // The frames of the excerpt are at its own rate (decision 0042).
        guard excerpt.sampleRate == sampleRate else { throw .otherSampleRate(excerpt.sampleRate) }
        // One different track for each lane: a track given twice is a wrong count, not a used ID.
        guard tracks.count == excerpt.lanes.count, Set(tracks).count == tracks.count else {
            throw .trackCount(excerpt.lanes.count)
        }
        // Both values are in 0...limit before the sum, so the sum cannot overflow.
        guard start.isInRange, excerpt.length.isInRange, (start + excerpt.length).isInRange else {
            throw .frameOutOfRange
        }
        let block = start..<(start + excerpt.length)
        var copy = self
        var taken = clipIDs
        var pasted: [ClipID] = []
        for (lane, id) in zip(excerpt.lanes, tracks) {
            let index = try trackIndex(id)
            var clips: [Clip] = []
            for clip in lane.clips {
                // A record of one ID never changes in a session, so a different record is a file of
                // another pool that only shares the ID (decision 0042).
                if let record = excerpt.files[clip.file], let present = files[clip.file], present != record {
                    throw .foreignFile(clip.file)
                }
                let placed = Clip(
                    id: Self.derivedID(of: clip.id, at: start + clip.start, taken: &taken), file: clip.file,
                    start: start + clip.start, offset: clip.offset, length: clip.length, gain: clip.gain,
                    fades: clip.fades, crossfades: clip.crossfades, envelope: clip.envelope, ride: clip.ride)
                try check(placed, on: self.tracks[index])
                clips.append(placed)
            }
            let cleared = excerpt.kind == .range ? [block] : clips.map(\.range)
            copy.tracks[index].clips.clear(cleared) { Self.derivedID(of: $0.id, at: $1, taken: &taken) }
            copy.tracks[index].clips.insert(sorted: clips)
            pasted += clips.map(\.id)
        }
        // Only a paste from another package adds words: its files are new records here. Each source
        // transcript gets a new ID, so a paste never merges two transcripts (decision 0055).
        for source in excerpt.transcripts.values.sorted(by: { $0.id < $1.id })
        where excerpt.pastesWords && source.words?.isEmpty == false {
            let id = copy.nextTranscriptID
            try copy.insertTranscript(Transcript(id: id, name: source.name, words: source.words))
        }
        self = copy
        return pasted
    }

    /// Duplicate (decision 0053): pastes a copy of `range` on `tracks` at the range end, over what is
    /// there. Nothing moves. A range with no frame throws `.emptyExcerpt`, because `paste` throws
    /// none. Returns the pasted IDs. A throw changes nothing.
    @discardableResult
    public mutating func duplicate(_ range: Range<Frames>, on tracks: [TrackID]) throws(SessionError) -> [ClipID] {
        let copy = try excerpt(of: range, on: tracks)
        guard copy.length > .zero else { throw .emptyExcerpt }
        return try paste(copy, at: range.upperBound, on: tracks)
    }

    /// Duplicate (decision 0053): pastes a copy of the whole `clips` after the last end of them, on the
    /// same tracks and with the same distances in time, over what is there. Nothing moves. A list with
    /// no clip throws `.emptyExcerpt`, and an unknown ID throws `.unknownClip`. Returns the pasted IDs.
    /// A throw changes nothing.
    @discardableResult
    public mutating func duplicate(_ clips: [ClipID]) throws(SessionError) -> [ClipID] {
        let (copy, end) = try clipSetExcerpt(clips)
        guard copy.length > .zero else { throw .emptyExcerpt }
        return try paste(copy, at: end, on: copy.lanes.map(\.source))
    }

    /// Splits each clip on each track that holds a frame strictly inside it. The frames go in
    /// descending order, so the IDs are those of single `split` calls in that order. A frame at a
    /// clip edge or in a gap does nothing. A repeated track or frame counts once, so the work grows
    /// with the distinct values only. Returns the IDs of the right parts.
    @discardableResult
    public mutating func splitClips(at frames: [Frames], on tracks: [TrackID]) throws(SessionError) -> [ClipID] {
        var indices: [Int] = []
        for id in tracks {
            let index = try trackIndex(id)
            if !indices.contains(index) { indices.append(index) }
        }
        let cuts = Set(frames).sorted(by: >)
        var taken = clipIDs
        var rights: [ClipID] = []
        for index in indices {
            for frame in cuts {
                guard let at = self.tracks[index].clips.index(cutting: frame) else { continue }
                let clip = self.tracks[index].clips[at]
                let right = Self.derivedID(of: clip.id, at: frame, taken: &taken)
                self.tracks[index].clips.split(at: at, frame: frame, rightID: right)
                rights.append(right)
            }
        }
        return rights
    }

    /// Moves the clips by `offset` and by `lanes` tracks (decision 0038). They keep their IDs. Every
    /// moved clip comes out of every lane first, so two moved clips never cut each other. A clip that
    /// does not move is cut under the new ranges; its right part gets "<id>@<moved end>". Only an
    /// offset of 0 with a lane offset of 0 changes nothing. The mode is that of `move`: `.noOverlap`
    /// throws `.overlap` for the first moved clip that covers a clip that stays, and `.crossfade`
    /// crossfades the joins with the covered clips. A throw changes nothing.
    public mutating func nudge(
        _ clips: [ClipID], by offset: Frames, lanes: Int = 0, mode: OverlapMode = .overwrite
    ) throws(SessionError) {
        // The offset is in -limit...limit before any sum, so a sum with a clip start cannot overflow.
        guard offset >= .zero - .limit, offset <= .limit else { throw .frameOutOfRange }
        // No move changes nothing, so it keeps the crossfades (decision 0036).
        if offset == .zero && lanes == 0 {
            if let missing = clips.first(where: { clip($0) == nil }) { throw .unknownClip(missing) }
            return
        }
        let moving = Set(clips)
        var moves: [(source: Int, clips: [Clip])] = []
        var found = 0
        for index in tracks.indices {
            let moved = tracks[index].clips.filter { moving.contains($0.id) }.map { clip in
                var clip = clip
                clip.start = clip.start + offset
                return clip
            }
            guard let first = moved.first else { continue }
            found += moved.count
            // The magnitude check comes first, so the sum cannot overflow.
            guard lanes.magnitude < UInt(tracks.count), tracks.indices.contains(index + lanes) else {
                throw .laneOutOfRange(first.id)
            }
            // The start is in range before the end sum, and the length is not more than the limit.
            guard moved.allSatisfy({ $0.start.isInRange && $0.end.isInRange }) else { throw .frameOutOfRange }
            if lanes != 0 { for clip in moved { try check(clip, on: tracks[index + lanes]) } }
            moves.append((index, moved))
        }
        if found < moving.count, let missing = clips.first(where: { clip($0) == nil }) { throw .unknownClip(missing) }
        var copy = self
        var taken = clipIDs
        for (source, _) in moves { copy.tracks[source].clips.remove(ids: moving) }
        if mode == .noOverlap {
            for (source, moved) in moves {
                for clip in moved {
                    if let covered = copy.tracks[source + lanes].clips.clips(overlapping: clip.range).first {
                        throw .overlap(clip.id, covered.id)
                    }
                }
            }
        }
        // One lane offset for all clips, so each target lane takes the sorted clips of one lane.
        for (source, moved) in moves {
            let covers = mode == .crossfade ? copy.dropCovers(moved, in: copy.tracks[source + lanes].clips) : [:]
            copy.tracks[source + lanes].clips.clear(moved.map(\.range)) {
                Self.derivedID(of: $0.id, at: $1, taken: &taken)
            }
            copy.tracks[source + lanes].clips.insert(sorted: moved)
            if mode == .crossfade { try copy.crossfadeDrops(covers, on: source + lanes, moving: moving) }
        }
        self = copy
    }
}
