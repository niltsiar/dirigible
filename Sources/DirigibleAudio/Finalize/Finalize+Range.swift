import DirigibleCore
import Foundation

/// The session of a take of free length: `before` with each clip of `clips` at its recorded time, where the later audio
/// of all tracks and the later markers moved by `move`, the change of the length (decision 0037). `clips` has the whole
/// clip of each segment, and `fixed` is the session of the same take with a fixed length. Nil for a fixed length, and
/// when the move would cut another voice or break the sync of a take. Then `fixed` is the result. The markers of
/// `takeMarkers` stay, because they are at a word of the take.
func freeRangeTake(
    _ recording: Recording, clips: [(track: TrackID, clip: Clip)], fixed: Session, before: Session,
    keeping takeMarkers: Set<MarkerID>, in package: URL
) -> (session: Session, move: Frames)? {
    guard let range = recording.range, range.length == .free, let end = clips.map(\.clip.end).max() else { return nil }
    let replaced = recording.playheadFrame..<range.end
    let tracks = clips.map(\.track)
    guard before.otherVoice(in: replaced, besides: Set(tracks)) == nil else { return nil }
    var free = before
    do {
        // A session with a recording blocks each ripple.
        var ended = fixed
        try ended.setRecording(nil)
        guard !rippleBlocked(in: package)(ended) else { return nil }

        for capture in fixed.captures.values { try free.addCapture(capture) }
        for file in fixed.files.values { try free.addFile(file) }
        let kept = before.markers.values.filter { takeMarkers.contains($0.id) }
        for marker in kept { try free.removeMarker(marker.id) }
        try free.changeLength(
            of: replaced, by: end - range.end, on: before.tracks.map(\.id), naming: tracks,
            keeping: Set(before.passages.map(\.id)))
        for marker in kept { try free.setMarker(marker) }
        try free.clear(recording.playheadFrame..<end, on: tracks)
        for (track, clip) in clips { try free.place(clip, on: track) }
    } catch {
        return nil
    }
    return (free, end - range.end)
}

/// Joins the new clips of a take over a range on `track` to the audio around them (decision 0004 **Timing**).
/// `result` has the clips of each segment, and `before` is the session without them. `move` is that of a take that
/// moved the later audio (`freeRangeTake`), else nil. The stored reading comes after the gain, because it has the gain
/// too. The crossfades come last: the lane drops one whose join an edit breaks. A step that cannot do its work changes
/// nothing, so the take never stays pending for it. It calls `lostReading` when no reading can keep the old audio.
func joinRangeTake(
    _ recording: Recording, arm: Int, on track: TrackID, of result: Session, before: Session, move: Frames?,
    in package: URL, lostReading: (TrackID) -> Void
) -> Session {
    guard let range = recording.range, let index = result.tracks.firstIndex(where: { $0.id == track }) else {
        return result
    }
    let isNew = { (clip: Clip) in before.files[clip.file] == nil }
    var joined = result

    if let left = before.tracks[index].clips.last(where: { $0.start < recording.playheadFrame }) {
        let copied = gainWithoutCorrections(of: left, in: before, package: package)
        var gains: [ClipID: Gain] = [:]
        for clip in joined.tracks[index].clips where isNew(clip) {
            gains[clip.id] = Gain(dB: min(max(copied + clip.gain.dB, -Gain.levelLimit), Gain.levelLimit))
        }
        // Each clip is in `joined`, so the edit cannot throw.
        try? joined.setGains(gains)
    }

    if let last = joined.tracks[index].clips.last(where: isNew) {
        // A take of fixed length that ends early replaces only the audio up to its end.
        let end = move == nil ? min(range.end, last.end) : range.end
        do {
            try joined.storeReading(
                of: before, replaced: recording.playheadFrame..<end, movedBy: move ?? .zero, on: track,
                id: PassageID("take-\(recording.take)-\(arm)"))
        } catch {
            lostReading(track)
        }
    }

    for left in joined.tracks[index].clips.indices.dropLast() {
        let lane = joined.tracks[index].clips
        guard isNew(lane[left]) != isNew(lane[left + 1]) else { continue }
        let length = joined.edgeCrossfade(after: left, in: lane)
        // `edgeCrossfade` gives a length that the join holds.
        if length != .zero { try? joined.setCrossfades(lanes: [index: [(index: left, length: length)]]) }
    }
    return joined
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
