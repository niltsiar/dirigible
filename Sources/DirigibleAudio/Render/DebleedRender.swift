import AVFoundation
import DirigibleCore
import Foundation
import os

/// The run output of a mic take file that one clip file reads.
struct DebleedOutput: Hashable, Sendable {
    /// A 32-bit float WAV of the whole mic take file, with its channels, in the scratch folder.
    let url: URL
    /// The take file frame at frame 0 of the clip file: the offset of a declip level file, else 0.
    let offset: Int
}

/// The run output of the mic take files of a debleed level (decision 0087 D4 to D6, choice 3).
struct DebleedOutputs {
    /// The run output that each clip file of the level reads: a mic take file with a pair that
    /// renders, or a declip level file of one. The render of the level reads its clip runs from it.
    let files: [FileID: DebleedOutput]
    /// The clips that keep their file, with the reason (C22).
    let skipped: [ClipID: DebleedSkip]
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

    /// The canceller input of channel `channel` of the mic take file `mic` (plan gate 2 item 1): the
    /// take file, with the span of each run of `runs` on a rendered file of `mic` read from that file.
    /// Under a debleed level that file is a declip level (decision 0064 D6). Then the span of each clip
    /// of `runs` comes from the file of its run, because the handles of a run can cover a clip of
    /// another file. The input is a scratch file at `path` that the value does not remove. Nil when
    /// no run is on a rendered file of `mic`: then the run reads the take file.
    static func stitchedMic(
        _ mic: FileID, runs: [ClipRun], channel: Int, of session: Session, in package: URL, path: String
    ) throws(ClipRenderError) -> BleedScratchFile? {
        let rendered = runs.filter { $0.file != mic && session.root(of: $0.file).file == mic }
        guard !rendered.isEmpty else { return nil }
        let reads = try open([mic] + rendered.map(\.file), session, package: package, channel: channel)
        let folder = URL(filePath: path).deletingLastPathComponent()
        let file: BleedScratchFile
        var buffer = [Float](repeating: 0, count: 65_536)
        do throws(BleedScratchFault) {
            file = try BleedScratchFile(path: path, creating: true)
            func copy(_ source: BleedTakeFile, _ frames: Range<Int>, to frame: Int) throws(BleedScratchFault) {
                for first in stride(from: frames.lowerBound, to: frames.upperBound, by: buffer.count) {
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
        if let read = reads.values.first(where: \.readFault) { throw .sourceUnreadable(file: read.path, errno: EIO) }
        return file
    }
}

/// The scratch bytes of the debleed levels of `plan` at their peak (decision 0087 D12), for the
/// space check before the first write. Which pairs render is known only after the alignment, so
/// each mic take file of the clips of a debleed entry counts. For each frame: the stitched
/// reference (4 bytes), the output of each channel and the run output WAV (4 and 4 for each
/// channel), e and y of two directions of the channel in work (16), and its stitched mic (4) when a
/// clip of the entry is on a declip level, now or after a lower level of the plan. The alignment
/// holds less: two resampled references and a fit for each pair, and the drift snapshots.
func debleedScratchBytes(_ plan: ClipRenderPlan) -> Int64 {
    let session = plan.lowered
    var total: Int64 = 0
    for (index, level) in plan.levels.enumerated() {
        let below = Set(plan.levels[..<index].flatMap { $0.flatMap(\.clips) })
        for entry in level where entry.request.treatment.debleed != nil {
            var stitched: [FileID: Bool] = [:]
            for clip in entry.clips {
                // `renderLevels` sized the runs of the first level, which holds each clip of the plan.
                let file = session.clip(clip)!.clip.file
                let root = session.root(of: file).file
                stitched[root] = stitched[root] == true || file != root || below.contains(clip)
            }
            for (root, mic) in stitched {
                let file = session.files[root]!
                total += Int64(file.length.count) * Int64(20 + 8 * file.layout.channelCount + (mic ? 4 : 0))
            }
        }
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

/// The analysis and the canceller of a debleed level on `clips` (decision 0087 choice 3): the
/// alignment of every segment pair, then for each mic take file with a pair that renders and for
/// each of its channels the two directions as the two iterations of `concurrentPerform`, each with
/// its own state and scratch files, then the block choice and the suppressor of `debleed`, into the
/// run output. The canceller reads the stitched mic of the channel (`stitchedMic`). A run with under
/// 60 s of reference speech runs the forward direction only. One lock guards the frame counter, the
/// stop flag, and the results; each direction calls `progress` and `isCancelled` outside it before
/// each block. So a slow `isCancelled` in one direction does not stop the other, and a cancel stops
/// both within one block. A value of `progress` can come after a larger one, as in `autoLevel`.
/// The alignment gives the first part of `progress`, by its share of the passes over the frames.
/// The scratch files go to `scratch`, which the caller removes. A clip that `overlapping` gives, or
/// that meets no pair that renders, is in `skipped` with its reason.
func debleedOutputs(
    _ clips: [ClipID], _ debleed: Debleed, of session: Session, in package: URL, scratch: URL,
    progress: @escaping @Sendable (Double) -> Void, isCancelled: @escaping @Sendable () -> Bool
) throws(ClipRenderError) -> DebleedOutputs {
    let map = TakeMap.of(session, anchors: TakeAnchors.result(package)).map
    let overlaps = overlapping(clips, in: session)
    let candidates = clips.filter { !overlaps.contains($0) }
    let clipRuns: [ClipRun]
    do throws(SessionError) { clipRuns = try session.clipRuns(of: candidates) } catch { throw .session(error) }
    // The alignment counts four passes of each mic take file frame, and the run of each channel five.
    let work = Set(clipRuns.map { session.root(of: $0.file).file }).reduce((align: 0, runs: 0)) { work, mic in
        let file = session.files[mic]!
        return (work.align + 4 * file.length.count, work.runs + 5 * file.length.count * file.layout.channelCount)
    }
    let share = Double(work.align) / Double(max(1, work.align + work.runs))
    let runs = try DebleedReference.stored(debleed, session, map: map).align(
        session, map: map, clips: candidates, package: package, scratch: scratch,
        progress: { progress(share * $0) }, isCancelled: isCancelled)
    guard !isCancelled() else { throw .cancelled }
    var skipped = Dictionary(overlaps.map { ($0, DebleedSkip.overlap) }) { $1 }
    var (rendering, inputs) = ([DebleedReference.Run](), [FileID: [ClipRun]]())
    for clipRun in clipRuns {
        let root = session.root(of: clipRun.file)
        let run = runs.first { $0.mic == root.file }
        // A run can join a clip that meets a pair that renders and a clip that keeps its file (C22).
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
    // Each direction counts two passes, and the suppressor one, for each channel.
    let total = Double(rendering.reduce(0) { $0 + 5 * session.files[$1.mic]!.length.count * channels($1) })
    var (files, base) = ([FileID: DebleedOutput](), 0)
    for (index, run) in rendering.enumerated() {
        // A run in `rendering` has a pair that renders, so it has its stitched reference.
        let frames = session.files[run.mic]!.length.count
        let speech = BleedCanceller.speechBlocks(run.reference!, parameters)
        let both = Double(speech.filter { $0 }.count * parameters.blockSize) >= 60 * Double(session.sampleRate)
        var outputs: [BleedScratchFile] = []
        for channel in 0..<channels(run) {
            let name = "run-\(index)-channel-\(channel)"
            let stitched = try DebleedReference.stitchedMic(
                run.mic, runs: inputs[run.mic]!, channel: channel, of: session, in: package,
                path: scratch.appending(path: "\(name)-mic.f32").path)
            let start = base
            let results = try directions(
                run, input: stitched?.path, channel: channel, frames: frames, of: session, in: package,
                scratch: scratch, name: name, count: both ? 2 : 1, speech: speech, isCancelled: isCancelled
            ) { done in progress(share + (1 - share) * min(1, Double(start + done) / total)) }
            base += 4 * frames
            outputs.append(
                try suppress(
                    run, frames: frames, results: results, parameters: parameters, decibels: debleed.decibels,
                    scratch: scratch, name: name, isCancelled: isCancelled))
            // The caller removes the folder; these removals only bound the scratch bytes of a stereo run.
            for direction in results.indices {
                let paths = directionPaths(scratch, name: name, direction: direction)
                unlink(paths.error)
                unlink(paths.estimate)
            }
            if let stitched { unlink(stitched.path) }
            base += frames
            progress(share + (1 - share) * min(1, Double(base) / total))
        }
        let url = scratch.appending(path: "run-\(index).wav")
        try writeRunOutput(outputs, frames: frames, sampleRate: session.sampleRate, to: url)
        for clipRun in inputs[run.mic]! {
            files[clipRun.file] = DebleedOutput(url: url, offset: session.root(of: clipRun.file).offset.count)
        }
    }
    return DebleedOutputs(files: files, skipped: skipped)
}

/// The marks and the block energies of one direction (`BleedCanceller.direction`).
private typealias DirectionResult = (marks: [Bool], energy: [Float])

/// The scratch paths of the output and the estimate of direction `direction` of the channel run `name`.
private func directionPaths(_ scratch: URL, name: String, direction: Int) -> (error: String, estimate: String) {
    let name = "\(name)-direction-\(direction)"
    return (scratch.appending(path: "\(name)-e.f32").path, scratch.appending(path: "\(name)-y.f32").path)
}

/// The `count` directions of channel `channel` of `run` as the iterations of `concurrentPerform`.
/// Each iteration opens its own read of the mic, which is the stitched mic at `input` or else the
/// mic take file, its own read of the stitched reference, and its own scratch files. `progress`
/// gets the frames of all directions done.
private func directions(
    _ run: DebleedReference.Run, input: String?, channel: Int, frames: Int, of session: Session, in package: URL,
    scratch: URL, name: String, count: Int, speech: [Bool], isCancelled: @escaping @Sendable () -> Bool,
    progress: @escaping @Sendable (Int) -> Void
) throws(ClipRenderError) -> [DirectionResult] {
    struct State: Sendable {
        var done = 0
        var stopped = false
        var fault: ClipRenderError?
        var results: [Int: [Bool]] = [:]
        var energies: [Int: [Float]] = [:]
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let (mic, referencePath) = (run.mic, run.reference!.path)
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
                let (done, stopped) = state.withLock { state in
                    state.done += delta
                    return (state.done, state.stopped)
                }
                guard !stopped else { return false }
                // The caller closures can write to stdout or wait on stdin, so they run outside the lock.
                progress(done)
                guard !isCancelled() else {
                    state.withLock { $0.stopped = true }
                    return false
                }
                return true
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
            state.withLock { state in
                state.fault = state.fault ?? error
                state.stopped = true
            }
        }
    }
    let ended = state.withLock { $0 }
    if let fault = ended.fault { throw fault }
    guard !ended.stopped else { throw .cancelled }
    return (0..<count).map { (ended.results[$0]!, ended.energies[$0]!) }
}

/// The block choice of the directions of the channel run `name` and the suppressor, streamed into
/// a scratch file of the channel output. `isCancelled` is read before each block.
private func suppress(
    _ run: DebleedReference.Run, frames: Int, results: [DirectionResult], parameters: BleedCanceller.Parameters,
    decibels: Int, scratch: URL, name: String, isCancelled: () -> Bool
) throws(ClipRenderError) -> BleedScratchFile {
    var scratches: [BleedFileScratch] = []
    let output: BleedScratchFile
    do throws(BleedScratchFault) {
        for direction in results.indices {
            let paths = directionPaths(scratch, name: name, direction: direction)
            scratches.append(
                BleedFileScratch(
                    error: try BleedScratchFile(path: paths.error, creating: false),
                    estimate: try BleedScratchFile(path: paths.estimate, creating: false)))
        }
        output = try BleedScratchFile(path: scratch.appending(path: "\(name)-out.f32").path, creating: true)
    } catch {
        throw DebleedReference.scratchError(error, scratch)
    }
    var fault: ClipRenderError?
    let write = { (samples: UnsafeBufferPointer<Float>) in
        guard fault == nil else { return }
        do throws(BleedScratchFault) { try output.append(samples) } catch {
            fault = DebleedReference.scratchError(error, scratch)
        }
    }
    let suppressor = BleedSuppressor(parameters: parameters, strength: decibels, reference: run.reference!)
    let takesBackward =
        results.count == 2
        ? BleedCanceller.takesBackward(forward: results[0], backward: results[1], parameters: parameters)
        : [Bool](repeating: false, count: results[0].energy.count)
    BleedCanceller.choose(
        takesBackward, forward: scratches[0], backward: scratches[scratches.count - 1], frames: frames,
        parameters: parameters
    ) { error, estimate in
        guard fault == nil else { return }
        guard !isCancelled() else {
            fault = .cancelled
            return
        }
        suppressor.push(error: error, estimate: estimate, output: write)
    }
    suppressor.finish(output: write)
    if let fault { throw fault }
    if let code = scratches.lazy.compactMap(\.readFault).first {
        throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code)
    }
    return output
}

/// The channel outputs `outputs` of a run as one 32-bit float WAV of `frames` at `url`.
private func writeRunOutput(
    _ outputs: [BleedScratchFile], frames: Int, sampleRate: Int, to url: URL
) throws(ClipRenderError) {
    let name = url.deletingLastPathComponent().lastPathComponent
    let block = 65_536
    guard
        let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(sampleRate), channels: AVAudioChannelCount(outputs.count)),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block))
    else { throw .engine(status: kAudio_MemFullError) }
    do {
        // The file closes when the value goes, at the end of this scope.
        let file = try AVAudioFile(
            forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        for first in stride(from: 0, to: frames, by: block) {
            let count = min(block, frames - first)
            for (channel, output) in outputs.enumerated() {
                output.read(
                    first..<first + count,
                    into: UnsafeMutableBufferPointer(start: buffer.floatChannelData![channel], count: count))
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
        }
    } catch {
        throw .write(file: name, errno: posixCode(of: error) ?? EIO)
    }
    if let code = outputs.lazy.compactMap(\.readFault).first { throw .sourceUnreadable(file: name, errno: code) }
}
