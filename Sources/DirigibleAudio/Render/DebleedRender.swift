import AVFoundation
import DirigibleCore
import Foundation
import os

/// The run output of a mic take file that one clip file reads: a mic take file with a pair that
/// renders, or a declip level file of one (decision 0087 D4 to D6, choice 3).
struct DebleedOutput: Hashable, Sendable {
    /// A 32-bit float WAV of the whole mic take file, with its channels, in the scratch folder.
    let url: URL
    /// The take file frame at frame 0 of the clip file: the offset of a declip level file, else 0.
    let offset: Int
}

extension DebleedReference {
    /// The reference of a stored debleed level: its stored take files, not the clips of its track now
    /// (decision 0057 D3). A stored file with no take time is not in it.
    static func stored(_ debleed: Debleed, _ session: Session, map: TakeMap) -> DebleedReference {
        let files = debleed.files.compactMap { id in
            map.origins[id].map { TakeFile(id: id, origin: $0, kind: kind(of: id, in: session)) }
        }
        return DebleedReference(track: debleed.reference, files: files)
    }

    /// The canceller input of channel `channel` of the mic take file `mic`: the
    /// take file, with the span of each run of `runs` on a rendered file of `mic` read from that file.
    /// Under a debleed level that file is a declip level (decision 0064 D6). Then the span of each clip
    /// of `runs` comes from the file of its run, because the handles of a run can cover a clip of
    /// another file. The input is a scratch file at `path` that the value does not remove. Nil when
    /// no run is on a rendered file of `mic`: then the run reads the take file. With `output`, the
    /// rendered files are in `Clips/` of that folder (`renderClips(output:)`). `isCancelled` is read
    /// before each block, and a true throws `.cancelled`.
    static func stitchedMic(
        _ mic: FileID, runs: [ClipRun], channel: Int, of session: Session, in package: URL, output: URL? = nil,
        path: String, isCancelled: () -> Bool = { false }
    ) throws(ClipRenderError) -> BleedScratchFile? {
        let rendered = runs.filter { $0.file != mic && session.root(of: $0.file).file == mic }
        guard !rendered.isEmpty else { return nil }
        var reads = try open([mic], session, package: package, channel: channel)
        let files = try open(rendered.map(\.file), session, package: output ?? package, channel: channel)
        reads.merge(files) { $1 }
        let folder = URL(filePath: path).deletingLastPathComponent()
        let file: BleedScratchFile
        var buffer = [Float](repeating: 0, count: 65_536)
        var stopped = false
        do throws(BleedScratchFault) {
            file = try BleedScratchFile(path: path, creating: true)
            func copy(_ source: BleedTakeFile, _ frames: Range<Int>, to frame: Int) throws(BleedScratchFault) {
                for first in stride(from: frames.lowerBound, to: frames.upperBound, by: buffer.count) {
                    stopped = stopped || isCancelled()
                    guard !stopped else { return }
                    let count = min(buffer.count, frames.upperBound - first)
                    try buffer.withUnsafeMutableBufferPointer { buffer throws(BleedScratchFault) in
                        source.read(first..<first + count, into: buffer)
                        try file.write(
                            UnsafeBufferPointer(rebasing: buffer[0..<count]), at: frame + first - frames.lowerBound)
                    }
                }
            }
            try copy(reads[mic]!, 0..<reads[mic]!.length, to: 0)
            for run in rendered {
                let span = run.span.lowerBound.count..<run.span.upperBound.count
                try copy(reads[run.file]!, span, to: session.root(of: run.file).offset.count + span.lowerBound)
            }
            for run in runs where session.root(of: run.file).file == mic {
                let offset = session.root(of: run.file).offset.count
                for case let clip? in run.clips.map({ session.clip($0)?.clip }) {
                    let span = clip.offset.count..<(clip.offset + clip.length).count
                    try copy(reads[run.file]!, span, to: offset + span.lowerBound)
                }
            }
        } catch {
            throw scratchError(error, folder)
        }
        guard !stopped else { throw .cancelled }
        if let read = reads.values.first(where: \.readFault) { throw .sourceUnreadable(file: read.path, errno: EIO) }
        return file
    }
}

/// The scratch bytes of the debleed levels of `plan` at their peak (decision 0087 D12), for the
/// space check before the first write. Which pairs render is known only after the alignment, so
/// each mic take file of the clips of a debleed entry counts. For each frame: the stitched
/// reference (4 bytes), the output of each channel and the run output WAV (4 and 4 for each
/// channel), e and y of two directions of each channel (16 for each channel: the analysis keeps
/// them for another Strength), and the stitched mic of the channel in work (4) when a clip of the
/// entry is on a declip level, now or after a lower level of the plan. The alignment holds less:
/// two resampled references and a fit for each pair, and the drift snapshots. A first-level entry
/// with the key `reused` takes an analysis that is on the disk already, so it counts only the
/// output of each channel and the run output WAV.
func debleedScratchBytes(_ plan: ClipRenderPlan, reused: DebleedKey? = nil) -> Int64 {
    var total: Int64 = 0
    for (index, level) in plan.levels.enumerated() {
        let below = Set(plan.levels[..<index].flatMap { $0.flatMap(\.clips) })
        for entry in level {
            guard let debleed = entry.request.treatment.debleed else { continue }
            let outputsOnly = index == 0 && reused == DebleedKey(entry.clips, debleed, in: plan.lowered)
            total += debleedScratchBytes(entry.clips, in: plan.lowered, below: below, outputsOnly: outputsOnly)
        }
    }
    return total
}

/// The scratch bytes of a debleed entry on `clips` of `session`, by the rule of the plan count.
/// `below` holds the clips that a lower level renders first. The preview counts the clips of its
/// analysis with no clip below.
func debleedScratchBytes(
    _ clips: [ClipID], in session: Session, below: Set<ClipID> = [], outputsOnly: Bool = false
) -> Int64 {
    var stitched: [FileID: Bool] = [:]
    for clip in clips {
        // `renderLevels` sized the runs of the first level, which holds each clip of the plan.
        let file = session.clip(clip)!.clip.file
        let root = session.root(of: file).file
        stitched[root] = stitched[root] == true || file != root || below.contains(clip)
    }
    var total: Int64 = 0
    for (root, mic) in stitched {
        let file = session.files[root]!
        let bytes = outputsOnly ? 8 * file.layout.channelCount : 4 + 24 * file.layout.channelCount + (mic ? 4 : 0)
        total += Int64(file.length.count) * Int64(bytes)
    }
    return total
}

/// The clips of `clips` that cover take file samples of an earlier clip in timeline order on
/// another file of the same take file (decision 0087 D4 step 2): one stitched mic cannot hold
/// both levels under the debleed level, so the later clip keeps its file.
private func overlapping(_ clips: [ClipID], in session: Session) -> [ClipID] {
    var kept: [(file: FileID, root: FileID, span: Range<Int>)] = []
    var skipped: [ClipID] = []
    let placed = clips.compactMap { session.clip($0)?.clip }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    for clip in placed {
        let root = session.root(of: clip.file)
        let start = (clip.offset + root.offset).count
        let span = start..<start + clip.length.count
        if kept.contains(where: { $0.root == root.file && $0.file != clip.file && $0.span.overlaps(span) }) {
            skipped.append(clip.id)
        } else {
            kept.append((clip.file, root.file, span))
        }
    }
    return skipped
}

/// The analysis of a debleed level on `clips` (decision 0087 choice 3): the alignment of every
/// segment pair, then for each mic take file with a pair that renders and for each of its channels
/// the two directions as the two iterations of `concurrentPerform`, each with its own state and
/// scratch files. The canceller reads the stitched mic of the channel (`stitchedMic`). A run with
/// under 60 s of reference speech runs the forward direction only. The directions call `progress`
/// and `isCancelled` through `DebleedDirectionSteps` before each block, so a cancel stops both
/// within one block. When the pool has no free thread, `concurrentPerform` runs both directions on
/// the calling thread, one after the other. A value of `progress` can come after a larger one, as
/// in `autoLevel`. The alignment gives the first part of `progress`, by its share of the passes
/// over the frames. `stepped` gets each step of `DebleedStep` on the calling thread when it starts.
/// The files go to `scratch`, which the caller removes. A clip that `overlapping` gives, or that
/// meets no pair that renders, is in `skipped` with its reason. With `output`, the clip files that
/// are not take files are in `Clips/` of that folder (`renderClips(output:)`).
func debleedAnalysis(
    _ clips: [ClipID], _ debleed: Debleed, of session: Session, in package: URL, scratch: URL, output: URL? = nil,
    progress: @escaping @Sendable (Double) -> Void, stepped: (DebleedStep) -> Void = { _ in },
    isCancelled: @escaping @Sendable () -> Bool
) throws(ClipRenderError) -> DebleedAnalysis {
    let map = TakeMap.of(session, anchors: TakeAnchors.result(package)).map
    let overlaps = overlapping(clips, in: session)
    let candidates = clips.filter { !overlaps.contains($0) }
    let clipRuns: [ClipRun]
    do throws(SessionError) { clipRuns = try session.clipRuns(of: candidates) } catch { throw .session(error) }
    // The alignment counts four passes of each mic take file frame, and the directions of each
    // channel four.
    let work = Set(clipRuns.map { session.root(of: $0.file).file }).reduce((align: 0, runs: 0)) { work, mic in
        let file = session.files[mic]!
        return (work.align + 4 * file.length.count, work.runs + 4 * file.length.count * file.layout.channelCount)
    }
    let share = Double(work.align) / Double(max(1, work.align + work.runs))
    stepped(.lag)
    let runs = try DebleedReference.stored(debleed, session, map: map).align(
        session, map: map, clips: candidates, package: package, scratch: scratch,
        progress: { progress(share * $0) }, stepped: stepped, isCancelled: isCancelled)
    guard !isCancelled() else { throw .cancelled }
    var skipped = Dictionary(overlaps.map { ($0, DebleedSkip.overlap) }) { $1 }
    var (rendering, inputs) = ([DebleedReference.Run](), [FileID: [ClipRun]]())
    for clipRun in clipRuns {
        let root = session.root(of: clipRun.file)
        let run = runs.first { $0.mic == root.file }
        // A run can join a clip that meets a pair that renders and a clip that keeps its file.
        let kept = clipRun.clips.filter { id in
            guard let run, let clip = session.clip(id)?.clip else { return false }
            let span = (clip.offset + root.offset).count..<(clip.offset + clip.length + root.offset).count
            return run.pairs.contains { pair in
                guard case .renders = pair.outcome else { return false }
                return pair.span.overlaps(span)
            }
        }
        for clip in clipRun.clips where !kept.contains(clip) { skipped[clip] = .noPair }
        guard let run, !kept.isEmpty else { continue }
        if inputs[run.mic] == nil { rendering.append(run) }
        inputs[run.mic, default: []].append(clipRun)
    }
    let parameters = BleedCanceller.Parameters(sampleRate: session.sampleRate)
    let channels = { (run: DebleedReference.Run) in session.files[run.mic]!.layout.channelCount }
    // Each direction counts two passes for each channel.
    let total = Double(rendering.reduce(0) { $0 + 4 * session.files[$1.mic]!.length.count * channels($1) })
    var (analyzed, base) = ([DebleedAnalysis.Run](), 0)
    stepped(.directions)
    for (index, run) in rendering.enumerated() {
        // A run in `rendering` has a pair that renders, so it has its stitched reference. The new
        // name keeps the file after the value of the alignment goes, which removes its old name.
        let reference = scratch.appending(path: "run-\(index)-reference.f32").path
        guard rename(run.reference!.path, reference) == 0 else {
            throw .write(file: scratch.lastPathComponent, errno: errno)
        }
        let frames = session.files[run.mic]!.length.count
        var stopped = false
        let speech = BleedCanceller.speechBlocks(
            run.reference!, parameters,
            isCancelled: {
                stopped = isCancelled()
                return stopped
            })
        guard !stopped else { throw .cancelled }
        if let code = run.reference!.readFault { throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code) }
        let both = Double(speech.filter { $0 }.count * parameters.blockSize) >= 60 * Double(session.sampleRate)
        var results: [[DebleedDirectionResult]] = []
        for channel in 0..<channels(run) {
            let name = "run-\(index)-channel-\(channel)"
            let stitched = try DebleedReference.stitchedMic(
                run.mic, runs: inputs[run.mic]!, channel: channel, of: session, in: package, output: output,
                path: scratch.appending(path: "\(name)-mic.f32").path, isCancelled: isCancelled)
            let start = base
            results.append(
                try directions(
                    run.mic, reference: reference, input: stitched?.path, channel: channel, frames: frames,
                    of: session, in: package, scratch: scratch, name: name, count: both ? 2 : 1, speech: speech,
                    isCancelled: isCancelled
                ) { done in progress(share + (1 - share) * min(1, Double(start + done) / total)) })
            // The caller removes the folder; this removal only bounds the scratch bytes.
            if let stitched { unlink(stitched.path) }
            base += 4 * frames
            progress(share + (1 - share) * min(1, Double(base) / total))
        }
        let files = inputs[run.mic]!.map { ($0.file, session.root(of: $0.file).offset.count) }
        analyzed.append(
            DebleedAnalysis.Run(
                mic: run.mic, frames: frames, reference: reference, channels: results,
                files: Dictionary(files) { first, _ in first }))
    }
    return DebleedAnalysis(
        key: DebleedKey(clips, debleed, in: session), folder: scratch, runs: analyzed, skipped: skipped)
}

/// The `count` directions of channel `channel` of the mic take file `mic` as the iterations of
/// `concurrentPerform`. Each iteration opens its own read of the mic, which is the stitched mic at
/// `input` or else the mic take file, its own read of the stitched reference at `referencePath`,
/// and its own scratch files. `progress` gets the frames of all directions done.
private func directions(
    _ mic: FileID, reference referencePath: String, input: String?, channel: Int, frames: Int, of session: Session,
    in package: URL, scratch: URL, name: String, count: Int, speech: [Bool],
    isCancelled: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Int) -> Void
) throws(ClipRenderError) -> [DebleedDirectionResult] {
    struct State: Sendable {
        var fault: ClipRenderError?
        var results: [Int: [Bool]] = [:]
        var energies: [Int: [Float]] = [:]
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let steps = DebleedDirectionSteps(progress: progress, isCancelled: isCancelled)
    let parameters = BleedCanceller.Parameters(sampleRate: session.sampleRate)
    DispatchQueue.concurrentPerform(iterations: count) { direction in
        do throws(ClipRenderError) {
            let paths = directionPaths(scratch, name: name, direction: direction)
            let (reference, error, estimate): (BleedScratchFile, BleedScratchFile, BleedScratchFile)
            var stitched: BleedScratchFile?
            do throws(BleedScratchFault) {
                reference = try BleedScratchFile(path: referencePath, creating: false)
                error = try BleedScratchFile(path: paths.error, creating: true)
                estimate = try BleedScratchFile(path: paths.estimate, creating: true)
                if let input { stitched = try BleedScratchFile(path: input, creating: false) }
            } catch {
                throw DebleedReference.scratchError(error, scratch)
            }
            var take: BleedTakeFile?
            let source: any BleedBlockSource
            if let stitched {
                source = stitched
            } else {
                let file = try DebleedReference.open([mic], session, package: package, channel: channel)[mic]!
                take = file
                source = BleedTakeSpan(file: file, start: 0, frames: frames)
            }
            var output = BleedFileScratch(error: error, estimate: estimate)
            var counted = 0
            let result = BleedCanceller.direction(
                backward: direction == 1, mic: source, reference: reference, parameters: parameters, speech: speech,
                scratch: &output
            ) { frames in
                let delta = frames - counted
                counted = frames
                return steps.step(delta)
            }
            if let fault = output.writeFault { throw DebleedReference.scratchError(fault, scratch) }
            if let code = reference.readFault ?? stitched?.readFault {
                throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code)
            }
            if let take, take.readFault { throw .sourceUnreadable(file: take.path, errno: EIO) }
            state.withLock { state in
                state.results[direction] = result.marks
                state.energies[direction] = result.energy
            }
        } catch {
            state.withLock { $0.fault = $0.fault ?? error }
            steps.stop()
        }
    }
    let ended = state.withLock { $0 }
    if let fault = ended.fault { throw fault }
    guard !steps.stopped else { throw .cancelled }
    return (0..<count).map { (ended.results[$0]!, ended.energies[$0]!) }
}
