import DirigibleCore
import Foundation

/// A passage further than this under `clipTarget` has no speech: a pause or room tone.
private let speechFloor = 15.0

/// Levels the new clips of a take over a range to the passage that they replace (decision 0031 **At stop**).
/// `before` is the session with the pending take, and `take` is the result of its finalize. The new clips of one track
/// get one delta. A track whose old passage has no speech keeps its gains. It reads the files as `autoLevel`.
func levelRangeTake(_ take: FinalizedTake, before: Session, in package: URL) -> Session {
    var clips: Set<ClipID> = []
    var targets: [TrackID: Double] = [:]
    for (id, range) in take.replaced {
        guard let old = before.track(id), let new = take.session.track(id)?.clips,
            let passage = playedLoudness(range, of: old, in: before, package: package),
            passage.value >= clipTarget(old.layout) - speechFloor
        else { continue }
        targets[id] = passage.value
        clips.formUnion(new.filter { before.files[$0.file] == nil }.map(\.id))
    }
    return autoLevel(clips, .equallyPerTrack, targets: targets, of: take.session, in: package).session
}

/// The loudness of the clips of `track` inside `range`, with the gain, the envelope, and the ride of each. Nil with
/// no gated block. A file that does not read counts as no audio.
private func playedLoudness(_ range: Range<Frames>, of track: Track, in session: Session, package: URL) -> LUFS? {
    let parts = track.clips.clips(overlapping: range).compactMap { clip -> Loudness? in
        var part = clip
        part.start = max(clip.start, range.lowerBound)
        part.offset = clip.offset + (part.start - clip.start)
        part.length = min(clip.end, range.upperBound) - part.start
        return (try? clipLoudness(part, in: session, package: package))?.loudness.withGain(clip.gain)
    }
    return Loudness(union: parts).integrated
}
