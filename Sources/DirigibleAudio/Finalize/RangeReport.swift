import DirigibleCore
import Foundation

/// What the user must know of one track of a take over a range (decision 0090): words that can be missing from the
/// timeline, and old audio that is left in the range or that no reading holds. The library gives the facts, and each
/// front end its text.
public struct RangeReport: Hashable, Sendable {
    public let take: Int
    public let track: TrackID
    /// The end of the range.
    public let end: Frames
    /// The frames from the playhead to the first audio of the take, when it came late.
    public var late: Frames?
    /// The last clip of the take, when it ends at the end of the range while its file goes on with speech.
    public var speechAfterEnd: ClipID?
    /// The old audio that the take left right after its last clip. `facts(in:)` gives it.
    public var oldAudio: Range<Frames>?
    /// The old clips that the take left in the range, each with the frame of its file where the range ends. An edit
    /// can move audio from after the range to the time of a deleted clip, so a time does not tell which audio is old.
    var oldClips: [ClipID: Frames] = [:]
    /// The segments that have a file, when the track has no clip of the take.
    public var noClip: [SegmentName] = []
    /// True when no reading holds the audio that the take replaced. The save kept a backup that has it. An Undo gives
    /// it back too, where there is one.
    public var losesReading = false

    /// The facts that `session` still has: an Undo, a revert, and an edit can take the take, a clip, or the old audio
    /// away.
    func facts(in session: Session) -> RangeReport {
        var report = self
        report.oldClips = [:]
        report.noClip = noClip.filter { session.files[FileID($0.stem)] != nil }
        report.speechAfterEnd = speechAfterEnd.flatMap { session.clip($0)?.clip.id }
        guard session.tracks.contains(where: { $0.clips.contains(where: isOfTake) }) else {
            (report.late, report.losesReading) = (nil, false)
            return report
        }
        report.oldAudio = oldAudio(in: session)
        return report
    }

    fileprivate func isOfTake(_ clip: Clip) -> Bool { SegmentName(id: clip.id.rawValue)?.take == take }

    private func oldAudio(in session: Session) -> Range<Frames>? {
        guard let clips = session.track(track)?.clips, let last = clips.lastIndex(where: isOfTake) else { return nil }
        let old = clips[(last + 1)...].prefix { clip in oldClips[clip.id].map { clip.offset < $0 } ?? false }
        guard let first = old.first, let final = old.last, let limit = oldClips[final.id] else { return nil }
        return first.start..<min(final.end, final.start + (limit - final.offset))
    }
}

extension [RangeReport] {
    /// The reports after a take or a placement: a new one takes the place of the one of its take and track. A reading
    /// that the take lost in `session`, the session of before, stays lost.
    func replacing(with new: [RangeReport], in session: Session) -> [RangeReport] {
        var (kept, new) = (self, new)
        for index in new.indices {
            let report = new[index]
            guard let old = kept.firstIndex(where: { $0.take == report.take && $0.track == report.track }) else {
                continue
            }
            if kept.remove(at: old).facts(in: session).losesReading { new[index].losesReading = true }
        }
        return kept + new
    }
}

extension Studio {
    /// What the user must know of each track of a take over a range since the last take start, as far as the session
    /// still has it.
    public var rangeReports: [RangeReport] { takeReports.map { $0.facts(in: session) } }
}

extension TakeResult {
    /// The late starts of the tracks with no report of this take. A report has its own late start.
    public func lateStarts(besides reports: [RangeReport]) -> Set<TrackID> {
        lateStarts.subtracting(reports.filter { $0.take == take }.map(\.track))
    }
}

/// The report of each track of `take`, whose clips have their last gains in `session`. None for a take with no range,
/// and for a placement that gives no clip. It reads the take files off the main actor.
func rangeReports(of take: FinalizedTake, in session: Session, package: URL, isPlacement: Bool) -> [RangeReport] {
    guard let join = take.join else { return [] }
    let (before, start, end) = (join.before, join.recording.playheadFrame, join.range.end)
    return join.arms.compactMap { arm, id -> RangeReport? in
        guard let track = session.track(id) else { return nil }
        var report = RangeReport(take: join.recording.take, track: id, end: end)
        let clips = track.clips.filter(report.isOfTake)
        guard let replaced = take.replaced[id], let first = clips.first, let last = clips.last else {
            if isPlacement { return nil }
            let files = session.files.keys.filter { before.files[$0] == nil }
            report.noClip = files.compactMap { SegmentName(stem: $0.rawValue) }.filter { $0.arm == arm }.sorted()
            return report
        }
        if first.start > start { report.late = first.start - start }
        if last.end == end, hasSpeech(after: last, on: track, in: session, package: package) {
            report.speechAfterEnd = last.id
        }
        // A take of free length replaces the whole range, so it leaves no old clip.
        for clip in track.clips where clip.start >= replaced.upperBound && clip.start < end {
            report.oldClips[clip.id] = clip.offset + min(clip.length, end - clip.start)
        }
        report.losesReading = take.lostReadings.contains(id)
        return report
    }
}

/// True when the first loudness block of the file after `clip` has speech at the gain of the clip. A shorter rest has no
/// block, so it has none.
private func hasSpeech(after clip: Clip, on track: Track, in session: Session, package: URL) -> Bool {
    guard let meter = LoudnessMeter(sampleRate: session.sampleRate, layout: track.layout) else { return false }
    var rest = clip
    rest.offset = clip.offset + clip.length
    rest.length = min(
        Frames(LoudnessMeter.blockSteps * meter.stepFrames), (session.files[clip.file]?.length ?? .zero) - rest.offset)
    guard rest.length > .zero,
        let loudness = (try? clipLoudness(rest, in: session, package: package))?.loudness.withGain(clip.gain).integrated
    else { return false }
    return loudness.value >= clipTarget(track.layout) - speechFloor
}
