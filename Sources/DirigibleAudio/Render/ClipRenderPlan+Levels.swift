import AudioToolbox
import DirigibleCore
import Foundation
import os

/// Renders the levels of `plan` in order, with one `renderClips` call for each entry: two
/// requests in one run of one file cannot share a call (`.mixedTreatments`). One space check
/// before the first call, for the bytes of the first level times the number of levels, and before
/// that, with a debleed level, one for those bytes and `debleedScratchBytes` with the key of
/// `analysis`; each later call checks no space. Before the space check, `checkDownloaded` refuses a
/// file of a debleed entry that is not on this Mac, but not for the first-level entry of `analysis`,
/// whose files the analysis read. Each call gets the band of its run frames in the frames of that
/// bound. The progress reports a value only when it rises by 0.1 % or more, and 1 comes once, after
/// the last call. A throw removes the files of each earlier call. A plan with no level gives
/// `plan.lowered`, `plan.skipped`, and no file. The outcome holds the de-clip results of all calls.
/// Each clip stores the treatment of `leavingOut`, so no debleed level that this render writes names
/// a recording of the microphone of its clip. An entry of a debleed level first runs
/// `debleedAnalysis` in a scratch folder `<package>/.debleed-<UUID>.tmp` of its own, which goes at
/// each end, or takes `analysis` when its key is the key of a first-level entry; then
/// `DebleedAnalysis.outputs` at the Strength of the entry. Its call renders only the clips that the
/// analysis does not skip. In a plan that asks for no debleed, an analysis with no pair that renders
/// skips each clip of its entry. A skipped clip gets back its clip of `plan.session`, so it keeps
/// its file and its stored levels, no later level renders it, and the outcome holds it only in
/// `skipped`. A new file that only a skipped clip played leaves the pool, `made`, and the disk, and
/// when no clip moved, the outcome holds `plan.session`. The render owns the folder of `analysis` and
/// removes it at each end, and before the space check when no first-level entry has its key. In the
/// directions of an analysis, a value of `progress` can come after a larger one (`debleedAnalysis`).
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
    for (index, level) in plan.levels.enumerated() {
        for entry in level {
            guard let debleed = entry.request.treatment.debleed,
                index > 0 || given?.key != DebleedKey(entry.clips, debleed, in: plan.lowered)
            else { continue }
            try DebleedReference.checkDownloaded(
                entry.clips, debleed, of: plan.lowered, in: package, isDownloaded: isDownloaded)
        }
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
    var ownRequests = OwnRequests()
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
                    return (clips: [clip], treatment: ownRequests.request(entry.request, of: root)!.treatment)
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
        if !skipped.isEmpty {
            let used = session.filesInUse
            let unused = session.files.filter { plan.session.files[$0.key] == nil && !used.contains($0.key) }
            do throws(SessionError) { try session.removeFiles(Set(unused.keys)) } catch { throw .session(error) }
            let names = Set(unused.values.map(\.path))
            removeMadeFiles(made.filter { names.contains($0.lastPathComponent) })
            made.removeAll { names.contains($0.lastPathComponent) }
            if session.tracks == plan.session.tracks { session = plan.session }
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
