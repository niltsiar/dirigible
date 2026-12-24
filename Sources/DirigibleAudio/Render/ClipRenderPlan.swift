import AudioToolbox
import DirigibleCore
import Foundation

/// The renders of one request (decisions 0057, 0064 D6): for each clip, the levels of
/// `levelRequests`, or one new level on top when the request changes no stored level. So each kind
/// is in one level at most.
struct ClipRenderPlan {
    /// The session of the request, before the plan lowered a clip.
    let session: Session
    /// The session with each clip of `levels` moved below the lowest level that it renders again.
    /// Each other clip keeps its file, offset, gain, and envelope.
    let lowered: Session
    /// The renders in order. Each level holds one entry for each distinct request of its clips.
    let levels: [[(clips: [ClipID], request: ClipRenderRequest)]]
    /// The clips that need no render.
    let unchanged: [ClipID]
    /// The clips with a debleed level that has no reference file but recordings of their microphone.
    /// They keep their clip and are in no level.
    var skipped: [ClipID: DebleedSkip] = [:]
    /// True when the request holds a debleed: then a level with no pair that renders refuses the
    /// render. A stored level with no such pair is a skip of its clips (decision 0087 D4).
    var asksBleed = false
}

/// The plan of `request` on `clips`. A clip is unchanged when each level that `levelRequests`
/// rebuilds equals its stored level, and its file covers the span with handles that `clipRuns`
/// gives for it on the source of the lowest rebuilt level. A stored level enters as `.effect`
/// requests, so a request that the render measures is never unchanged. So a trim in, a split half,
/// or a deleted middle needs no render, and a trim out to the edge of the rendered file renders
/// again. The compare reads the requests of the clip with `leavingOut`, so a stored level that names
/// a recording of the microphone of its clip renders again, and a clip with a debleed that has no
/// file left is in `skipped`. The entries hold the requests with the shared reference files, so the
/// clips of one request keep one analysis. It throws the refusals of `Session.lower`.
func clipRenderPlan(
    _ clips: [ClipID], request: ClipRenderRequest, in session: Session
) throws(SessionError) -> ClipRenderPlan {
    var lowered = session
    var renders: [(clip: ClipID, requests: [ClipRenderRequest])] = []
    var unchanged: [ClipID] = []
    var skipped: [ClipID: DebleedSkip] = [:]
    var seen: Set<ClipID> = []
    var ownRequests = OwnRequests()
    for clip in clips where seen.insert(clip).inserted {
        let chain = session.origins(of: clip)
        let rebuilt = levelRequests(request, on: chain.map(\.treatment))
        let requests = rebuilt?.requests ?? [ClipRenderRequest(request.treatment)]
        var own = requests
        if let file = session.clip(clip)?.clip.file {
            let root = session.root(of: file).file
            own = requests.compactMap { ownRequests.request($0, of: root) }
        }
        guard own.count == requests.count else {
            skipped[clip] = .noPair
            continue
        }
        guard let lowest = rebuilt?.lowest else {
            renders.append((clip, requests))
            continue
        }
        var below = lowered
        try below.lower([clip], levels: lowest + 1)
        if own == chain[...lowest].reversed().map({ ClipRenderRequest($0.treatment) }),
            let file = session.clip(clip)?.clip.file, let length = session.files[file]?.length
        {
            // The frames of the file of the clip, in the frames of the source of the level.
            let start = chain[...lowest].reduce(Frames.zero) { $0 + $1.offset }
            let span = try below.clipRuns(of: [clip])[0].span
            if start <= span.lowerBound, span.upperBound <= start + length {
                unchanged.append(clip)
                continue
            }
        }
        lowered = below
        renders.append((clip, requests))
    }
    let depth = renders.map(\.requests.count).max() ?? 0
    let levels = (0..<depth).map { index in
        var entries: [(clips: [ClipID], request: ClipRenderRequest)] = []
        for render in renders where index < render.requests.count {
            let request = render.requests[index]
            if let at = entries.firstIndex(where: { $0.request == request }) {
                entries[at].clips.append(render.clip)
            } else {
                entries.append(([render.clip], request))
            }
        }
        return entries
    }
    return ClipRenderPlan(
        session: session, lowered: lowered, levels: levels, unchanged: unchanged, skipped: skipped,
        asksBleed: request.kinds.contains(.debleed))
}

/// The levels that a render of `request` builds again on a clip with the origin chain `chain`, top
/// first as `Session.origins(of:)` gives it (decisions 0057 D4, 0064 D6), or nil when the request
/// changes no level: then the render puts a new level on top. Each requested kind goes to the
/// lowest level that holds it; else it joins the lowest level whose kept kinds (not removed, not
/// moved to another level) hold a later kind of the chain; else it goes in one new level on top,
/// which each such kind shares. So bottom to top, each kind of a level comes after each kind of
/// the levels below it. `lowest` is the index in `chain` of the lowest level that holds a set or
/// removed kind, or that a kind joins. `requests` are, bottom first, that level and each level
/// above it from `ClipRenderRequest.level(_:taking:)` (a level with no effect left goes), then the
/// new level. `clipRenderPlan` and the preview window call it; only `clipRenderPlan` applies the
/// unchanged rule.
///
/// A debleed is alone in its level, directly above the declip level or at the bottom, so the declip
/// reads the unfiltered mic (decision 0064 D6). A new debleed level goes there: a stored level of
/// declip and later kinds splits into the declip level, the debleed level, and the rest, and the
/// declip level renders again. A new declip under a debleed level goes in a new level under it.
func levelRequests(
    _ request: ClipRenderRequest, on chain: [Treatment]
) -> (lowest: Int, requests: [ClipRenderRequest])? {
    // Top level first, as `chain`, with the new levels of the debleed rules. `source` is the index
    // in `chain` that a rebuild from each level lowers the clip to.
    var levels = chain.map(\.effects)
    var source = Array(chain.indices)
    var place: [Effect.Kind: Int] = [:]
    var split: Int?
    func holding(_ kind: Effect.Kind) -> Int? { levels.lastIndex { $0.contains { $0.kind == kind } } }
    if request.kinds.contains(.debleed), holding(.debleed) == nil, let bottom = levels.indices.last {
        let declip = levels[bottom].filter { $0.kind == .declip }
        if declip.isEmpty {
            (levels, source) = (levels + [[]], source + [bottom])
            place[.debleed] = bottom + 1
        } else if declip.count < levels[bottom].count {
            levels[bottom].removeAll { $0.kind == .declip }
            (levels, source) = (levels + [[], declip], source + [bottom, bottom])
            (place[.debleed], split) = (bottom + 1, bottom + 2)
        } else if bottom > 0 {
            levels.insert([], at: bottom)
            source.insert(bottom - 1, at: bottom)
            place[.debleed] = bottom
        }
    }
    if request.kinds.contains(.declip), holding(.declip) == nil, !request.removed.contains(.debleed),
        let debleed = holding(.debleed)
    {
        levels.insert([], at: debleed + 1)
        source.insert(source[debleed], at: debleed + 1)
        place[.declip] = debleed + 1
    }
    let held = levels.map { Set($0.map(\.kind)) }
    // Top level first, so the lowest level of a match is the last one.
    for kind in request.kinds where place[kind] == nil { place[kind] = held.lastIndex { $0.contains(kind) } }
    let kept = held.indices.map { index in
        held[index].filter { !request.removed.contains($0) && place[$0, default: index] == index }
    }
    for kind in request.kinds where place[kind] == nil {
        place[kind] = kept.lastIndex { $0.contains { $0.rawValue > kind.rawValue } }
    }
    guard
        let lowest = held.indices.last(where: { index in
            index == split || !held[index].isDisjoint(with: request.touched) || place.values.contains(index)
        })
    else { return nil }
    let rebuilt = (0...lowest).reversed().compactMap { index in
        request.level(levels[index], taking: request.kinds.filter { place[$0] == index })
    }
    let top = request.removing(request.kinds.filter { place[$0] != nil })
    return (source[lowest], rebuilt + (top.map { [$0] } ?? []))
}

/// The keys of the analyses that `renderLevels` can take for `plan`: one for each debleed entry of
/// the first level.
func firstLevelKeys(_ plan: ClipRenderPlan) -> [DebleedKey] {
    (plan.levels.first ?? []).compactMap { entry in
        entry.request.treatment.debleed.map { DebleedKey(entry.clips, $0, in: plan.lowered) }
    }
}

/// The keys of `firstLevelKeys` for the plan of `request` on `clips`, resolved and planned as
/// `renderRequest` does. Empty when the resolve or the plan refuses: the render then refuses too.
func renderKeys(_ clips: [ClipID], request: ClipRenderRequest, of session: Session, in package: URL) -> [DebleedKey] {
    guard !clips.isEmpty, let request = try? request.resolved(clips, in: session, package: package),
        let plan = try? clipRenderPlan(clips, request: request, in: session)
    else { return [] }
    return firstLevelKeys(plan)
}

/// The debleed cancel test: in a debug build, at the step that `DIRIGIBLE_DEBLEED_HOLD` names, the
/// child writes `hold <step>` on stderr with its scratch folder made, so the line names the step. Then
/// it waits for the interrupt.
func debleedHold(_ step: DebleedStep, isCancelled: () -> Bool) {
    #if DEBUG
        if ProcessInfo.processInfo.environment["DIRIGIBLE_DEBLEED_HOLD"] == "\(step)" {
            try? FileHandle.standardError.write(contentsOf: Data("hold \(step)\n".utf8))
            while !isCancelled() { usleep(1_000) }
        }
    #endif
}

/// The one entry of a render request (decision 0057): `clipRenderPlan` on `session`, the role
/// check of each clip of `clips`, also of an unchanged clip, then `renderLevels`. A request that
/// needs no render gives `session`, no file, and `unchanged`; a request for no clip gives `session`
/// and no file before the resolve. A request with a de-ess throws
/// `deessRefused` before the plan: the de-ess plays live on the track, and a stored de-ess level
/// enters the plan as a level, not as a request (decision 0086). The render owns the folder of
/// `analysis` and removes it at each end, also when it throws before `renderLevels`.
/// `Studio.renderClips` and `ClipRenderWork` call it. It blocks: never call it on the main actor.
package func renderRequest(
    _ clips: [ClipID], request: ClipRenderRequest, of session: Session, in package: URL,
    freeBytes: () -> Int64, component: (Int) -> AudioComponentDescription = { _ in .soundIsolation },
    readFault: ReadFault? = nil, isDownloaded: (URL) -> Bool = sourceIsDownloaded, analysis: DebleedAnalysis? = nil,
    progress: @escaping @Sendable (Double) -> Void = { _ in },
    isCancelled: @escaping @Sendable () -> Bool = { false }
) throws(ClipRenderError) -> ClipRenderOutcome {
    var owned = analysis
    defer { owned?.remove() }
    guard !request.kinds.contains(.deess) else { throw .deessRefused }
    guard !clips.isEmpty else { return ClipRenderOutcome(session: session, made: [], clips: [], unchanged: []) }
    let request = try request.resolved(clips, in: session, package: package)
    let plan: ClipRenderPlan
    do throws(SessionError) { plan = try clipRenderPlan(clips, request: request, in: session) } catch {
        throw .session(error)
    }
    try request.treatment.checkRoles(of: clips, in: session)
    owned = nil
    var outcome = try renderLevels(
        plan, in: package, freeBytes: freeBytes, component: component, readFault: readFault,
        isDownloaded: isDownloaded, analysis: analysis, progress: progress, isCancelled: isCancelled)
    outcome.treatment = request.treatment
    return outcome
}
