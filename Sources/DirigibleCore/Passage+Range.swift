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

    /// The present length of the passage. The `length` of the reading that plays can be another number
    /// after an edit that moves a part or an edge.
    var length: Frames { full.upperBound - full.lowerBound }
    var coveredAtStart: Frames { visible.lowerBound - full.lowerBound }
    var coveredAtEnd: Frames { full.upperBound - visible.upperBound }
}

extension Session {
    /// The range of the passage from its clips on `track`, nil with no clip there. Parts on another track and a
    /// foreign clip between two parts do not change it.
    func passageRange(_ id: PassageID, on track: TrackID) -> PassageRange? {
        guard let lane = self.track(track)?.clips, let passage = passages.first(where: { $0.id == id }),
            let playing = passage.readings.first(where: { $0.number == passage.playing })
        else { return nil }
        var linked: [(index: Int, position: Frames)] = []
        for (index, clip) in lane.enumerated() {
            if let link = clip.link, link.passage == id { linked.append((index, link.position)) }
        }
        guard let first = linked.first, let last = linked.last, let lowest = linked.map({ $0.position }).min(),
            let highest = linked.map({ $0.position }).max()
        else { return nil }
        let (head, tail) = (lane[first.index], lane[last.index])
        // A position gives an edge only when the parts are in order at that end. A clip that goes past the
        // reading makes the range longer.
        let start = first.position == lowest ? min(head.start, head.start - first.position) : head.start
        let end = last.position == highest ? max(tail.end, tail.start + playing.length - last.position) : tail.end
        let floor = first.index > 0 ? lane[first.index - 1].end : .zero
        let roof = last.index + 1 < lane.count ? lane[last.index + 1].start : end
        return PassageRange(full: start..<end, visible: max(start, floor)..<min(end, roof))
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
