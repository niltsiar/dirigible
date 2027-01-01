/// Where a passage is on one track now (decision 0090).
struct PassageRange: Hashable, Sendable {
    /// Why a swap cannot replace the passage as one range.
    enum Refusal: Error, Hashable {
        case noClip
        case twoTracks
        /// This clip is not of the passage, and it is between two parts of it.
        case foreignClip(ClipID)
    }

    /// The range with its covered frames. It can start before frame 0 after a drag.
    let full: Range<Frames>
    /// The part of `full` from frame 0 on that no neighbor covers. It holds each linked clip.
    let visible: Range<Frames>
    /// The frames at each end that the last swap did not place and that no linked clip holds now. A neighbor can
    /// cover them, or they are silent.
    let unplacedAtStart: Frames
    let unplacedAtEnd: Frames

    /// The present length of the passage. The `length` of the reading that plays can be another number
    /// after an edit that moves a part or an edge.
    var length: Frames { full.upperBound - full.lowerBound }
    var coveredAtStart: Frames { visible.lowerBound - full.lowerBound }
    var coveredAtEnd: Frames { full.upperBound - visible.upperBound }
    /// The frames at each end that only the list has.
    var listedAtStart: Frames { max(coveredAtStart, unplacedAtStart) }
    var listedAtEnd: Frames { max(coveredAtEnd, unplacedAtEnd) }
}

extension PassageRange {
    /// `linked` has the index of each clip of the passage in `lane`, in order. Nil with no clip.
    init?(of passage: Passage, linked: [Int], in lane: ClipLane) {
        let positions = linked.compactMap { lane[$0].link?.position }
        guard let first = linked.first, let last = linked.last, let firstPosition = positions.first,
            let lastPosition = positions.last, let lowest = positions.min(), let highest = positions.max(),
            let positionEnd = zip(linked, positions).map({ lane[$0].length + $1 }).max()
        else { return nil }
        let (head, tail) = (lane[first], lane[last])
        let playing = passage.playingReading
        // A trim or a roll to the outside puts these frames in a clip.
        let unplacedAtStart = max(.zero, min(passage.unplacedAtStart, lowest))
        let unplacedAtEnd = max(.zero, min(passage.unplacedAtEnd, playing.length - positionEnd))
        // A position gives an edge only when the parts are in order at that end. A clip that goes past the
        // reading makes the range longer.
        let start =
            firstPosition == lowest ? min(head.start, head.start - firstPosition) : head.start - unplacedAtStart
        let end =
            lastPosition == highest
            ? max(tail.end, tail.start + playing.length - lastPosition) : tail.end + unplacedAtEnd
        let floor = first > 0 ? lane[first - 1].end : .zero
        let roof = last + 1 < lane.count ? lane[last + 1].start : end
        self.init(
            full: start..<end, visible: max(start, floor)..<min(end, roof), unplacedAtStart: unplacedAtStart,
            unplacedAtEnd: unplacedAtEnd)
    }
}

extension Session {
    /// The range of the passage from its clips on `track`, nil with no clip there. Parts on another track and a
    /// foreign clip between two parts do not change it.
    func passageRange(_ id: PassageID, on track: TrackID) -> PassageRange? {
        guard let lane = self.track(track)?.clips, let passage = passages.first(where: { $0.id == id }) else {
            return nil
        }
        return PassageRange(of: passage, linked: lane.indices.filter { lane[$0].link?.passage == id }, in: lane)
    }

    /// Each track with a clip of the passage, for the text of a list: the frames that the passage has there, from
    /// its first to its last one that no neighbor covers, and its present length with the covered ones.
    package func passageParts(_ id: PassageID) -> [(track: TrackID, range: Range<Frames>, length: Frames)] {
        tracks.compactMap { track in
            passageRange(id, on: track.id).map { (track.id, $0.visible, $0.length) }
        }
    }

    /// The track and the range that a swap of readings replaces. A neighbor over an end is no reason to refuse.
    func swapRange(of id: PassageID) throws(PassageRange.Refusal) -> (track: TrackID, range: PassageRange) {
        let holders = tracks.filter { $0.clips.contains { $0.link?.passage == id } }
        guard let track = holders.first, let range = passageRange(id, on: track.id) else { throw .noClip }
        guard holders.count == 1 else { throw .twoTracks }
        if let foreign = track.clips.clips(overlapping: range.visible).first(where: { $0.link?.passage != id }) {
            throw .foreignClip(foreign.id)
        }
        return (track.id, range)
    }
}
