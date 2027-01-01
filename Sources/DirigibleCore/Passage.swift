public typealias PassageID = ID<Passage>

/// A range of one track that was recorded more than once (decision 0090): each reading of it, and the
/// number of the reading that plays. The clips on the timeline that link to the passage give the present
/// length of the range.
public struct Passage: Hashable, Sendable {
    public let id: PassageID
    /// The layout of the track, so of the file of each clip.
    public let layout: ChannelLayout
    /// The number of the reading that plays.
    public let playing: Int
    public let readings: [Reading]
    /// The frames at each end of the reading that plays that the last swap did not place, because a neighbor
    /// covered them. No clip of the timeline held them then, so the list keeps them when the neighbor goes.
    public let unplacedAtStart: Frames
    public let unplacedAtEnd: Frames

    /// The one check of a passage, for the reader and for an edit that stores a reading. `files` is the
    /// pool. Each clip passes the checks of a clip on a track with `layout`, so a swap can place it.
    init(
        id: PassageID, layout: ChannelLayout, playing: Int, readings: [Reading], unplacedAtStart: Frames = .zero,
        unplacedAtEnd: Frames = .zero, files: [FileID: AudioFile]
    ) throws(SessionError) {
        try Session.checkText(id.rawValue)
        var numbers: Set<Int> = []
        for reading in readings {
            let number = reading.number
            guard Reading.numbers.contains(number), numbers.insert(number).inserted else {
                throw .invalidPassage(id, .number(number))
            }
            guard reading.length > .zero, reading.length.isInRange else {
                throw .invalidPassage(id, .length(reading: number))
            }
            guard !reading.clips.isEmpty else { throw .invalidPassage(id, .noClip(reading: number)) }
            var clipIDs: Set<ClipID> = []
            for clip in reading.clips {
                try Session.checkText(clip.id.rawValue)
                try Session.check(
                    clip, layout: layout, files: files, mismatch: .invalidPassage(id, .layout(clip.file)))
                guard clip.link == nil else { throw .linkedClip(clip.id) }
                guard clipIDs.insert(clip.id).inserted else { throw .duplicateID(clip.id.rawValue) }
                guard clip.end <= reading.length else {
                    throw .invalidPassage(id, .clipPastEnd(clip.id, reading: number))
                }
            }
            for (left, right) in zip(reading.clips, reading.clips.dropFirst()) where right.start < left.end {
                throw .overlap(right.id, left.id)
            }
            // The lane sorts its clips, so it cannot check their order.
            _ = try ClipLane(validating: reading.clips)
        }
        guard let played = readings.first(where: { $0.number == playing }) else {
            throw .invalidPassage(id, .playing(playing))
        }
        guard unplacedAtStart.isInRange, unplacedAtEnd.isInRange, unplacedAtStart + unplacedAtEnd < played.length
        else { throw .invalidPassage(id, .unplaced) }
        (self.id, self.layout, self.playing, self.readings) = (id, layout, playing, readings)
        (self.unplacedAtStart, self.unplacedAtEnd) = (unplacedAtStart, unplacedAtEnd)
    }

    /// The reading that plays, as the list has it. The initializer refuses a `playing` that names no reading.
    var playingReading: Reading { readings.first { $0.number == playing }! }

    /// The passage with `reading` in place of the one with its number. The reading `playing` plays, with these
    /// unplaced frames.
    func replacing(
        _ reading: Reading, playing: Int, unplacedAtStart: Frames, unplacedAtEnd: Frames, files: [FileID: AudioFile]
    ) throws(SessionError) -> Passage {
        try Passage(
            id: id, layout: layout, playing: playing,
            readings: readings.map { $0.number == reading.number ? reading : $0 },
            unplacedAtStart: unplacedAtStart, unplacedAtEnd: unplacedAtEnd, files: files)
    }
}

extension Session {
    /// The session without each passage that no clip of a track names (decision 0090). An edit applies it only
    /// at its end, because a move takes the clip out and puts it in again. `History.init` does not apply it, so
    /// a finalize applies it before its write.
    package var withoutEmptyPassages: Session {
        guard !passages.isEmpty else { return self }
        let named = Set(tracks.lazy.flatMap(\.clips).compactMap { $0.link?.passage })
        var swept = self
        swept.passages.removeAll { !named.contains($0.id) }
        return swept
    }
}

/// One reading of a passage. A clip can have the ID of a clip of a track.
public struct Reading: Hashable, Sendable {
    /// With this limit, 1 more than the highest number cannot overflow.
    static let numbers = Recording.takes

    /// Counts from 1 in the passage.
    public let number: Int
    /// It holds the silence at the edges too. Of the reading that plays, it gives only how far the range
    /// goes after the last clip.
    public let length: Frames
    /// The start of each clip counts from the start of the passage.
    public let clips: [Clip]
}

/// The passage that a clip of a track is a part of.
public struct PassageLink: Hashable, Sendable {
    public let passage: PassageID
    /// The frame of the passage where the clip starts. Negative after a trim to the outside.
    public let position: Frames

    /// The link of a clip whose first frame is `frames` later in the passage.
    func moved(by frames: Frames) -> PassageLink { PassageLink(passage: passage, position: position + frames) }
}
