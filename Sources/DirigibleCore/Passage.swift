public typealias PassageID = ID<Passage>

/// A range of one track that was recorded more than once (decision 0090): each reading of it, and the
/// number of the reading that plays. The present length of the range is not a field: the clips on the
/// timeline that link to the passage give it.
public struct Passage: Hashable, Sendable {
    public let id: PassageID
    /// The layout of the track, so of the file of each clip.
    public let layout: ChannelLayout
    /// The number of the reading that plays.
    public let playing: Int
    public let readings: [Reading]
}

/// One reading of a passage. The clips are a list and not a `ClipLane`, because a lane refuses a
/// crossfade with no partner. A clip can have the ID of a clip of a track.
public struct Reading: Hashable, Sendable {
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
}
