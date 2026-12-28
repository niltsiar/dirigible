import DirigibleCore
import Foundation

/// The values that a measure of the de-clip depends on (decision 0064 C17): the file, the clip run
/// that the render measures, and the de-clip percent. The preview measures the de-clip alone, so a
/// rumble corner is not in the key.
struct PreviewMeasure: Hashable, Sendable {
    let file: FileID
    let run: Range<Frames>
    let declip: Int
}

/// The frames of a window in the file that the timeline plays for its clip. Two windows with one value
/// play the same frames of the clip.
struct PlacedSpan: Hashable, Sendable {
    let file: FileID
    let span: Range<Frames>
}

/// The audio that a preview renders: frames `span` of `file`, the first `leadIn` of which the
/// preview drops, through one chain for each request of `levels`, bottom first. The chain also
/// reads `tail` frames past `span` and drops them, so a clipped run across the window end gets the
/// fill of the render. `tail` and `measure` are set only when the lowest level holds a de-clip.
/// `placed` is the window with no lead-in in the current file of the clip.
struct PreviewWindow: Hashable, Sendable {
    let file: FileID
    let span: Range<Frames>
    let leadIn: Int
    var tail = 0
    let levels: [ClipRenderRequest]
    let placed: PlacedSpan
    var measure: PreviewMeasure?
    /// Set when a level is a debleed: then that level reads the run output of the analysis. Over
    /// other levels, the Preview job renders them first, and the window plays `above` their output.
    var debleed: DebleedSource?

    /// The window of the levels from the debleed level up, on `rendered`, the session in which a
    /// Preview job rendered the levels under it (`DebleedAnalysis.rendered`): the same frames of the
    /// file of `clip` there. `lowered` is the session of the window. The job rendered the run of the
    /// clip with its handles of 10 s or more, so the file holds the lead-in.
    func above(in rendered: Session, lowered: Session, clip: ClipID) throws(SessionError) -> PreviewWindow {
        guard let old = lowered.clip(clip)?.clip, let new = rendered.clip(clip)?.clip else {
            throw .unknownClip(clip)
        }
        let shift = old.offset - new.offset
        return PreviewWindow(
            file: new.file, span: span.lowerBound - shift..<span.upperBound - shift, leadIn: leadIn,
            levels: Array(levels.drop { $0.treatment.debleed == nil }), placed: placed, debleed: debleed)
    }
}

/// What a debleed analysis of a preview reads: the clips of the render entry of the window clip on
/// `session`, each lowered to the source of the lowest level that the window renders again, as the
/// render plan lowers them, and in `key.below` the entries under the debleed level. `clip` is the
/// clip of the window. `skipped` is the skip that the plan gives it, and `asksBleed` is the value of the
/// plan.
struct DebleedSource: Hashable, Sendable {
    let key: DebleedKey
    let debleed: Debleed
    let session: Session
    let clip: ClipID
    let skipped: DebleedSkip?
    let asksBleed: Bool
}

/// The window of a preview of `request` on `clip`, one of the clips `clips` of the request
/// (decision 0054). The levels are those of `levelRequests`, as the clip render builds them, at
/// any setting: a preview has no unchanged rule. On a clip with such levels, it reads the source
/// of the lowest one at the origin offset, so a preview never stacks; else the clip file. The
/// window is 10 s long, or the whole clip when the clip is shorter. It starts at `playhead` when it
/// is inside the clip, else at the clip start, and moves back when it would pass the clip end. It
/// reads up to 1 s of lead-in before the start, to the file start. With a de-clip in the lowest
/// level, it also reads up to 1 s of tail past the end, to the end of the clip run that the render
/// measures (0064 D9): the run of the first-level entry of `clipRenderPlan` that holds `clip`, or
/// the run of `clip` alone when the request leaves it unchanged, since the render keeps its file.
/// A debleed request must be resolved (`ClipRenderRequest.resolved`).
func previewWindow(
    of clip: ClipID, among clips: [ClipID], request: ClipRenderRequest, playhead: Frames, in session: Session
) throws(SessionError) -> PreviewWindow {
    guard let placed = session.clip(clip)?.clip else { throw .unknownClip(clip) }
    var source = session
    var levels = [request]
    if let rebuilt = levelRequests(request, on: session.origins(of: clip).map(\.treatment)) {
        try source.lower([clip], levels: rebuilt.lowest + 1)
        levels = rebuilt.requests
    }
    guard let lowered = source.clip(clip)?.clip else { throw .unknownClip(clip) }
    let rate = session.sampleRate
    let length = min(10 * rate, lowered.length.count)
    let wanted = lowered.offset + (placed.range.contains(playhead) ? playhead - placed.start : .zero)
    let start = Frames(min(wanted.count, (lowered.offset + lowered.length).count - length))
    let end = start + Frames(length)
    let leadIn = min(start.count, rate)
    let lowest = levels[0].treatment
    let shift = lowered.offset - placed.offset
    var window = PreviewWindow(
        file: lowered.file, span: (start - Frames(leadIn))..<end, leadIn: leadIn, levels: levels,
        placed: PlacedSpan(file: placed.file, span: start - shift..<end - shift))
    if let index = levels.firstIndex(where: { $0.treatment.debleed != nil }),
        let debleed = levels[index].treatment.debleed
    {
        window.debleed = try debleedSource(
            debleed, at: index, of: clip, among: clips, request: request, levels: levels, lowered: source, in: session)
    }
    if let declip = lowest.declip {
        let plan = try clipRenderPlan(clips, request: request, in: session)
        let run: Range<Frames>
        if plan.unchanged.contains(clip) {
            run = try source.clipRuns(of: [clip])[0].span
        } else {
            let runs = try plan.lowered.clipRuns(of: plan.levels.first?.first { $0.clips.contains(clip) }?.clips ?? [])
            run = runs.first { $0.clips.contains(clip) }?.span ?? end..<end
        }
        window.tail = min(rate, max(0, (run.upperBound - end).count))
        window.measure = PreviewMeasure(file: lowered.file, run: run, declip: declip.percent)
    }
    return window
}

/// The source of a window whose debleed level is `levels[index]`, as `renderLevels` renders it: the
/// entry of the render plan with `clip` at that level on the lowered session of the plan, and each
/// entry under it that holds one of its clips, so the declip runs, the analysis, and the key equal
/// those of the render. So the key holds no clip that the plan leaves unchanged or skips. Such a clip
/// takes its own levels alone on `lowered`, the session of the window.
private func debleedSource(
    _ debleed: Debleed, at index: Int, of clip: ClipID, among clips: [ClipID], request: ClipRenderRequest,
    levels: [ClipRenderRequest], lowered: Session, in session: Session
) throws(SessionError) -> DebleedSource {
    let plan = try clipRenderPlan(clips, request: request, in: session)
    guard index < plan.levels.count, let entry = plan.levels[index].first(where: { $0.clips.contains(clip) }) else {
        let below = levels[..<index].map { DebleedKey.Below(clips: [clip], request: $0) }
        return DebleedSource(
            key: DebleedKey([clip], debleed, in: lowered, below: below), debleed: debleed, session: lowered, clip: clip,
            skipped: plan.skipped[clip], asksBleed: plan.asksBleed)
    }
    let below = plan.levels[..<index].flatMap { level in
        level.filter { $0.clips.contains { entry.clips.contains($0) } }.map {
            DebleedKey.Below(clips: $0.clips, request: $0.request)
        }
    }
    return DebleedSource(
        key: DebleedKey(entry.clips, debleed, in: plan.lowered, below: below), debleed: debleed,
        session: plan.lowered, clip: clip, skipped: nil, asksBleed: plan.asksBleed)
}
