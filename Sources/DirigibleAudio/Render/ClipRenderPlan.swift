import AudioToolbox
import DirigibleCore
import Foundation
import os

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
    for clip in clips where seen.insert(clip).inserted {
        let chain = session.origins(of: clip)
        let rebuilt = levelRequests(request, on: chain.map(\.treatment))
        let requests = rebuilt?.requests ?? [ClipRenderRequest(request.treatment)]
        var own = requests
        if let file = session.clip(clip)?.clip.file {
            let root = session.root(of: file).file
            own = requests.compactMap { $0.leavingOut(root) }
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

/// Renders the levels of `plan` in order, with one `renderClips` call for each entry: two
/// requests in one run of one file cannot share a call (`.mixedTreatments`). One space check
/// before the first call, for the bytes of the first level times the number of levels, and before
/// that, with a debleed level, one for those bytes and `debleedScratchBytes` with the key of
/// `analysis`; each later call checks no space. Each call gets the band of its run frames in the
/// frames of that bound. The progress reports a value only when it rises by 0.1 % or more, and 1
/// comes once, after the last call. A throw removes the files of each earlier call. A plan with no
/// level gives `plan.lowered`, `plan.skipped`, and no file. The outcome holds the de-clip results of
/// all calls. Each clip stores the treatment of `leavingOut`, so no debleed level that this render
/// writes names a recording of the microphone of its clip. An entry of a debleed level first runs
/// `debleedAnalysis` in a scratch folder `<package>/.debleed-<UUID>.tmp` of its own, which goes at
/// each end, or takes `analysis` when its key is the key of a first-level entry; then
/// `DebleedAnalysis.outputs` at the Strength of the entry. Its call renders only the clips that the
/// analysis does not skip. In a plan that asks for no debleed, an analysis with no pair that renders
/// skips each clip of its entry. A skipped clip gets back its clip of `plan.session`, so it keeps its
/// file and its stored levels, no later level renders it, and the outcome holds it only in `skipped`.
/// The render owns the folder of `analysis` and removes it at each end, and before the space check
/// when no first-level entry has its key. In the directions of an analysis, a value of `progress` can
/// come after a larger one (`debleedAnalysis`).
func renderLevels(
    _ plan: ClipRenderPlan, in package: URL, freeBytes: () -> Int64,
    component: (Int) -> AudioComponentDescription = { _ in .soundIsolation }, readFault: ReadFault? = nil,
    isDownloaded: (URL) -> Bool = sourceIsDownloaded, analysis offered: DebleedAnalysis? = nil,
    progress: @escaping @Sendable (Double) -> Void = { _ in }, isCancelled: @escaping @Sendable () -> Bool = { false }
) throws(ClipRenderError) -> ClipRenderOutcome {
    var given = offered
    defer { given?.remove() }
    guard let first = plan.levels.first else {
        return ClipRenderOutcome(
            session: plan.lowered, made: [], clips: [], unchanged: plan.unchanged, skipped: plan.skipped)
    }
    if let analysis = given, !firstLevelKeys(plan).contains(analysis.key) {
        analysis.remove()
        given = nil
    }
    var bound = (frames: Int64(0), bytes: Int64(0))
    for entry in first {
        let size = try runSize(entry.clips, in: plan.lowered)
        bound = (bound.frames + size.frames, bound.bytes + size.bytes)
    }
    let total = Double(bound.frames) * Double(plan.levels.count)
    var bytes = bound.bytes * Int64(plan.levels.count)
    // The scratch of a debleed level is on disk while the WAVs of its level are written.
    let scratchBytes = debleedScratchBytes(plan, reused: given?.key)
    if scratchBytes > 0, let short = spaceShortfall(bytes: bytes + scratchBytes, freeBytes: freeBytes) {
        throw .space(needed: short.needed, free: short.free)
    }
    var session = plan.lowered
    var made: [URL] = []
    var order: [ClipID] = []
    var files: [ClipID: FileID] = [:]
    var repairs: [ClipID: ClipRepair] = [:]
    var done = 0.0
    // The directions of an analysis report from two threads. A rise of less than 0.1 % is not
    // reported: each call can make a main-actor task.
    let reported = OSAllocatedUnfairLock(initialState: 0.0)
    let rise: @Sendable (Double) -> Void = { value in
        let passes = reported.withLock { last in
            guard value < 1, value - last >= 0.001 else { return false }
            last = value
            return true
        }
        if passes { progress(value) }
    }
    var skipped = plan.skipped
    // Each analysis has its own folder: the analyses of one render name their files alike.
    var scratches: [URL] = []
    defer { for scratch in scratches { try? FileManager.default.removeItem(at: scratch) } }
    do throws(ClipRenderError) {
        for level in plan.levels {
            for entry in level {
                // A clip that a lower debleed level skipped keeps its clip, so no later level renders it.
                var clips = entry.clips.filter { skipped[$0] == nil }
                let (base, frames) = (done, Double(try runSize(clips, in: session).frames))
                var debleeded = [FileID: DebleedOutput]()
                if let debleed = entry.request.treatment.debleed {
                    // The analysis takes 40 % of the band of the entry, the outputs 10 %, and the write
                    // the rest. With a reused analysis, the outputs take the first half.
                    let reused = given.flatMap { $0.key == DebleedKey(clips, debleed, in: session) ? $0 : nil }
                    var analysis = reused
                    if reused == nil {
                        let scratch = try makeDebleedScratch(in: package)
                        scratches.append(scratch)
                        do throws(ClipRenderError) {
                            analysis = try debleedAnalysis(
                                clips, debleed, of: session, in: package, scratch: scratch,
                                progress: { [base, frames, total] in rise((base + $0 * frames * 0.4) / total) },
                                stepped: { debleedHold($0, isCancelled: isCancelled) }, isCancelled: isCancelled)
                        } catch {
                            // No pair of a stored level renders again: its clips are the skips below.
                            let noPair = error == .debleed(.noBleed) || error == .debleed(.noDriftFit)
                            guard noPair, !plan.asksBleed else { throw error }
                        }
                    }
                    if let analysis {
                        let start = reused == nil ? 0.4 : 0
                        debleeded = try analysis.outputs(
                            decibels: debleed.decibels,
                            progress: { rise((base + (start + $0 * (0.5 - start)) * frames) / total) },
                            isCancelled: isCancelled)
                    }
                    let reasons =
                        analysis?.skipped
                        ?? Dictionary(uniqueKeysWithValues: clips.map { ($0, DebleedSkip.noPair) })
                    // The plan lowered a skipped clip, and a lower declip level can have rendered it.
                    let skips = clips.filter { reasons[$0] != nil }
                    do throws(SessionError) { try session.putBack(skips, from: plan.session) } catch {
                        throw .session(error)
                    }
                    for clip in skips {
                        repairs.removeValue(forKey: clip)
                        if files.removeValue(forKey: clip) != nil { order.removeAll { $0 == clip } }
                    }
                    skipped.merge(reasons) { $1 }
                    clips.removeAll { skips.contains($0) }
                }
                guard !clips.isEmpty else {
                    done += frames
                    continue
                }
                let half = debleeded.isEmpty ? 0 : frames / 2
                // The clips of one run have one file, so one treatment.
                let groups = clips.map { clip in
                    // `runSize` refused an unknown clip, and the plan skips a clip with no file left.
                    let root = session.root(of: session.clip(clip)!.clip.file).file
                    return (clips: [clip], treatment: entry.request.leavingOut(root)!.treatment)
                }
                let outcome = try renderClips(
                    groups, of: session, in: package, bytes: bytes, debleeded: debleeded, freeBytes: freeBytes,
                    component: component, readFault: readFault, isDownloaded: isDownloaded,
                    progress: { rise((base + half + $0 * (frames - half)) / total) }, isCancelled: isCancelled)
                bytes = 0
                done += frames
                session = outcome.session
                made += outcome.made
                repairs.merge(outcome.repairs) { $1 }
                for clip in outcome.clips where files.updateValue(clip.file, forKey: clip.clip) == nil {
                    order.append(clip.clip)
                }
            }
        }
    } catch {
        removeMadeFiles(made)
        throw error
    }
    progress(1)
    return ClipRenderOutcome(
        session: session, made: made, clips: order.map { RenderedClip(clip: $0, file: files[$0]!) },
        unchanged: plan.unchanged, repairs: repairs, skipped: skipped, analyses: scratches.count)
}

/// The debleed cancel test: in a debug build, at the step that `DIRIGIBLE_DEBLEED_HOLD` names, the
/// child writes `hold <step>` on stderr with its scratch folder made, so the line names the step. Then
/// it waits for the interrupt.
private func debleedHold(_ step: DebleedStep, isCancelled: () -> Bool) {
    #if DEBUG
        if ProcessInfo.processInfo.environment["DIRIGIBLE_DEBLEED_HOLD"] == "\(step)" {
            try? FileHandle.standardError.write(contentsOf: Data("hold \(step)\n".utf8))
            while !isCancelled() { usleep(1_000) }
        }
    #endif
}

/// A new scratch folder of a debleed render in `package` (decision 0087 choice 3).
func makeDebleedScratch(in package: URL) throws(ClipRenderError) -> URL {
    let folder = package.appending(path: debleedScratchName(UUID()))
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    } catch {
        throw .write(file: folder.lastPathComponent, errno: posixCode(of: error) ?? EIO)
    }
    return folder
}

/// The frames and the WAV bytes of the runs of `clips` in `session`.
func runSize(_ clips: [ClipID], in session: Session) throws(ClipRenderError) -> (frames: Int64, bytes: Int64) {
    let runs: [ClipRun]
    do throws(SessionError) { runs = try session.clipRuns(of: clips) } catch { throw .session(error) }
    var size = (frames: Int64(0), bytes: Int64(0))
    for run in runs {
        let frames = Int64((run.span.upperBound - run.span.lowerBound).count)
        // `clipRuns` refuses a clip whose file is not in the pool.
        let channels = session.files[run.file]!.layout.channelCount
        size = (size.frames + frames, size.bytes + wavFileBytes(frames: frames, channels: channels))
    }
    return size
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
