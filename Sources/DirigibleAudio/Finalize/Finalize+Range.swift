import DirigibleCore
import Foundation

/// A take, or one segment of it, with its clips on the timeline: the result of the finalize and of a placement.
struct FinalizedTake: Sendable {
    var session: Session
    /// The frames that a take over a range replaced on each armed track with a clip of the take, in the session before
    /// the take. The stored reading and the target of the level both come from it.
    var replaced: [TrackID: Range<Frames>] = [:]
    /// The tracks where a new reading of `session` holds the audio that the take replaced.
    var newReadings: Set<TrackID> = []
    /// The tracks where no reading holds that audio (decision 0090).
    var lostReadings: Set<TrackID> = []
    /// Nil for a take with no range.
    var join: RangeJoin?

    /// The take with no new reading, for a session that does not save with them. Nil when it has none.
    var withoutNewReadings: FinalizedTake? {
        guard let join, !newReadings.isEmpty else { return nil }
        return joinRangeTake(join, losing: lostReadings.union(newReadings))
    }
}

/// What the join of a take over a range reads. No session of it has the recording of the take.
struct RangeJoin: Sendable {
    let recording: Recording
    let range: Recording.Range
    let arms: [(arm: Int, track: TrackID)]
    /// The session without the clips of the take.
    let before: Session
    /// The session with the clip of each segment up to the end of the range.
    let fixed: Session
    let package: URL
    /// The whole clip of each segment. A placement has none, so it always has a fixed length.
    var wholeClips: [(track: TrackID, clip: Clip)] = []
    /// The markers that stay at a word of a take of free length.
    var takeMarkers: Set<MarkerID> = []
}

/// The session of a take of free length: each whole clip at its recorded time, where the later audio of all tracks and
/// the later markers moved by `move`, the change of the length (decision 0037). Nil for a fixed length, and when the
/// move would cut another voice, break the sync of a take, or move a point that a swap back to the old audio would not
/// put back. Then `fixed` is the result.
///
/// A passage that the take joins gets its length from its new reading. On a track of `lost` there is none, so the ripple
/// changes it (decision 0090 **A ripple**).
private func freeRangeTake(_ join: RangeJoin, losing lost: Set<TrackID>) -> (session: Session, move: Frames)? {
    let (range, playhead, before) = (join.range, join.recording.playheadFrame, join.before)
    guard range.length == .free, let end = join.wholeClips.map(\.clip.end).max() else { return nil }
    let replaced = playhead..<range.end
    let tracks = join.wholeClips.map(\.track)
    guard before.otherVoice(in: replaced, besides: Set(tracks)) == nil, !rippleBlocked(in: join.package)(join.fixed)
    else { return nil }
    let move = end - range.end
    var keeping = Set(before.passages.map(\.id))
    for track in lost { keeping.subtract(before.joinedPassages(over: replaced, on: track)) }
    var free = before
    do {
        for capture in join.fixed.captures.values { try free.addCapture(capture) }
        for file in join.fixed.files.values { try free.addFile(file) }
        let kept = before.markers.values.filter { join.takeMarkers.contains($0.id) }
        for marker in kept { try free.removeMarker(marker.id) }
        for track in tracks where free.pointToLose(inTakeOver: replaced, movedBy: move, on: track) != nil { return nil }
        try free.changeLength(
            of: replaced, by: move, on: before.tracks.map(\.id), naming: tracks, keeping: keeping)
        for var marker in kept {
            // The user can add one after the device of the take went away.
            marker.position = min(marker.position, end)
            try free.setMarker(marker)
        }
        try free.joinChapters(from: before)
        try free.clear(playhead..<end, on: tracks)
        for (track, clip) in join.wholeClips { try free.place(clip, on: track) }
    } catch {
        return nil
    }
    return (free, move)
}

/// Joins the new clips of a take over a range to the audio around them on each armed track (decision 0004 **Timing**).
/// The stored reading comes after the gain, because it has the gain too. The crossfades come last: the lane drops one
/// whose join an edit breaks. A step that cannot do its work changes nothing, so the take never stays pending for it. A
/// track of `lost` gets no new reading. A track whose reading is refused goes there too.
func joinRangeTake(_ join: RangeJoin, losing lost: Set<TrackID> = []) -> FinalizedTake {
    let (before, playhead) = (join.before, join.recording.playheadFrame)
    let free = freeRangeTake(join, losing: lost)
    let placed = free?.session ?? join.fixed
    let isNew = { (clip: Clip) in before.files[clip.file] == nil }
    var take = FinalizedTake(session: placed, lostReadings: lost, join: join)

    for (arm, track) in join.arms {
        guard let clips = placed.track(track)?.clips.filter(isNew), let last = clips.last else { continue }

        if let left = before.track(track)?.clips.last(where: { $0.start < playhead }) {
            let copied = gainWithoutCorrections(of: left, in: before, package: join.package)
            var gains: [ClipID: Gain] = [:]
            for clip in clips {
                gains[clip.id] = Gain(dB: min(max(copied + clip.gain.dB, -Gain.levelLimit), Gain.levelLimit))
            }
            // Each clip is in the session, so the edit cannot throw.
            try? take.session.setGains(gains)
        }

        // A take of fixed length that ends early replaces only the audio up to its end.
        let replaced = playhead..<(free == nil ? min(join.range.end, last.end) : join.range.end)
        take.replaced[track] = replaced
        if !lost.contains(track) {
            do {
                let isStored = try take.session.storeReading(
                    of: before, replaced: replaced, movedBy: free?.move ?? .zero, on: track,
                    id: PassageID("take-\(join.recording.take)-\(arm)"))
                if isStored { take.newReadings.insert(track) }
            } catch {
                return joinRangeTake(join, losing: lost.union([track]))
            }
        }
        crossfadeEdges(of: track, in: &take.session, isNew: isNew)
    }
    return take
}

/// Gives each join of a new clip and an old one on `track` its automatic crossfade.
private func crossfadeEdges(of track: TrackID, in session: inout Session, isNew: (Clip) -> Bool) {
    guard let index = session.tracks.firstIndex(where: { $0.id == track }) else { return }
    for left in session.tracks[index].clips.indices.dropLast() {
        let lane = session.tracks[index].clips
        guard isNew(lane[left]) != isNew(lane[left + 1]) else { continue }
        let length = session.edgeCrossfade(after: left, in: lane)
        // `edgeCrossfade` gives a length that the join holds.
        if length != .zero { try? session.setCrossfades(lanes: [index: [(index: left, length: length)]]) }
    }
}

/// The gain of `clip` in dB without the gains that only give back the level of a file that a conversion or a
/// render scaled down from over full scale. The sidecar of a take file has its correction (decision 0071). A file
/// with no record of one has none.
private func gainWithoutCorrections(of clip: Clip, in session: Session, package: URL) -> Double {
    let root = session.files[session.root(of: clip.file).file]
    let renders = session.origins(ofFile: clip.file).reduce(0) { $0 + $1.addedGain.dB }
    var conversion = 0.0
    if let root, root.isTakeFile, let name = SegmentName(stem: root.id.rawValue),
        let data = try? readPackageFile("\(captureFolderName)/\(name.sidecarName)", in: package)
    {
        conversion = (try? Sidecar.decode(data))?.finalized?.conversionGain.dB ?? 0
    }
    return clip.gain.dB - renders - (root?.drift?.addedGain.dB ?? 0) - conversion
}
