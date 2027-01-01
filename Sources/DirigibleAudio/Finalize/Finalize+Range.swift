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

/// A take, or one segment of it, with its clips on the timeline: the result of the finalize and of a placement.
struct FinalizedTake: Sendable {
    var session: Session
    /// The frames that a take over a range replaced on each armed track with a clip of the take, in the session before
    /// the take. The stored reading and the target of the level both come from it.
    var replaced: [TrackID: Range<Frames>] = [:]
    /// The tracks where no reading holds the audio that the take replaced (decision 0090).
    var lostReadings: Set<TrackID> = []
}

/// Joins the new clips of a take over a range to the audio around them on each track of `arms` (decision 0004
/// **Timing**). `placed` has the clips of each segment, and `before` is the session without them. `move` is that of a
/// take that moved the later audio (`freeRangeTake`), else nil. The stored reading comes after the gain, because it has
/// the gain too. The crossfades come last: the lane drops one whose join an edit breaks. A step that cannot do its work
/// changes nothing, so the take never stays pending for it.
func joinRangeTake(
    _ recording: Recording, arms: [(arm: Int, track: TrackID)], of placed: Session, before: Session, move: Frames?,
    in package: URL
) -> FinalizedTake {
    var take = FinalizedTake(session: placed)
    guard let range = recording.range else { return take }
    let isNew = { (clip: Clip) in before.files[clip.file] == nil }

    for (arm, track) in arms {
        guard let clips = placed.track(track)?.clips.filter(isNew), let last = clips.last else { continue }

        if let left = before.track(track)?.clips.last(where: { $0.start < recording.playheadFrame }) {
            let copied = gainWithoutCorrections(of: left, in: before, package: package)
            var gains: [ClipID: Gain] = [:]
            for clip in clips {
                gains[clip.id] = Gain(dB: min(max(copied + clip.gain.dB, -Gain.levelLimit), Gain.levelLimit))
            }
            // Each clip is in the session, so the edit cannot throw.
            try? take.session.setGains(gains)
        }

        // A take of fixed length that ends early replaces only the audio up to its end.
        let replaced = recording.playheadFrame..<(move == nil ? min(range.end, last.end) : range.end)
        take.replaced[track] = replaced
        do {
            try take.session.storeReading(
                of: before, replaced: replaced, movedBy: move ?? .zero, on: track,
                id: PassageID("take-\(recording.take)-\(arm)"))
        } catch {
            take.lostReadings.insert(track)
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
