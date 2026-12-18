import AVFoundation
import DirigibleCore
import Foundation
import os

/// The run output of the mic take files of a debleed level (decision 0087 D4 to D6, choice 3).
struct DebleedOutputs {
    /// The run output of each mic take file with a pair that renders: a mono 32-bit float WAV of the
    /// whole take file in the scratch folder. The render of the level reads its clip runs from it.
    let files: [FileID: URL]
    /// The clips whose runs meet no pair that renders. They keep their file (C22).
    let skipped: [ClipID]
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
}

/// The analysis and the canceller of a debleed level on `clips` (decision 0087 choice 3): the
/// alignment of every segment pair, then for each mic take file with a pair that renders the two
/// directions as the two iterations of `concurrentPerform`, each with its own state and scratch
/// files, then the block choice and the suppressor of `debleed` into the run output. A run with under
/// 60 s of reference speech runs the forward direction only. One lock guards the frame counter, the
/// stop flag, and the results; each direction calls `progress` and `isCancelled` outside it before
/// each block. So a slow `isCancelled` in one direction does not stop the other, and a cancel stops
/// both within one block. A value of `progress` can come after a larger one, as in `autoLevel`.
/// The scratch files go to `scratch`, which the caller removes.
func debleedOutputs(
    _ clips: [ClipID], _ debleed: Debleed, of session: Session, in package: URL, scratch: URL,
    progress: @escaping @Sendable (Double) -> Void, isCancelled: @escaping @Sendable () -> Bool
) throws(ClipRenderError) -> DebleedOutputs {
    let map = TakeMap.of(session, anchors: TakeAnchors.result(package)).map
    let runs = try DebleedReference.stored(debleed, session, map: map).align(
        session, map: map, clips: clips, package: package, scratch: scratch)
    guard !isCancelled() else { throw .cancelled }
    let clipRuns: [ClipRun]
    do throws(SessionError) { clipRuns = try session.clipRuns(of: clips) } catch { throw .session(error) }
    var (skipped, rendering) = ([ClipID](), [DebleedReference.Run]())
    for clipRun in clipRuns {
        guard let file = session.files[clipRun.file] else { throw .session(.unknownFile(clipRun.file)) }
        // The run reads a mono take file only: no declip span and no second channel.
        guard file.origin == nil, file.layout.channelCount == 1 else {
            throw .effectUnavailable(status: kAudio_UnimplementedError)
        }
        let span = clipRun.span.lowerBound.count..<clipRun.span.upperBound.count
        guard let run = runs.first(where: { $0.mic == clipRun.file }),
            run.pairs.contains(where: { pair in
                guard case .renders = pair.outcome else { return false }
                return pair.span.overlaps(span)
            })
        else {
            skipped += clipRun.clips
            continue
        }
        if !rendering.contains(where: { $0.mic == run.mic }) { rendering.append(run) }
    }
    let parameters = BleedCanceller.Parameters(sampleRate: session.sampleRate)
    // Each direction counts two passes, and the suppressor one.
    let total = Double(rendering.reduce(0) { $0 + 5 * session.files[$1.mic]!.length.count })
    var (files, base) = ([FileID: URL](), 0)
    for (index, run) in rendering.enumerated() {
        // A run in `rendering` has a pair that renders, so it has its stitched reference.
        let reference = run.reference!
        let frames = session.files[run.mic]!.length.count
        let speech = BleedCanceller.speechBlocks(reference, parameters)
        let both = Double(speech.filter { $0 }.count * parameters.blockSize) >= 60 * Double(session.sampleRate)
        let start = base
        let results = try directions(
            run, frames: frames, of: session, in: package, scratch: scratch, index: index, count: both ? 2 : 1,
            speech: speech, isCancelled: isCancelled
        ) { done in progress(min(1, Double(start + done) / total)) }
        base += 4 * frames
        files[run.mic] = try suppress(
            run, frames: frames, results: results, parameters: parameters, decibels: debleed.decibels,
            scratch: scratch, index: index, isCancelled: isCancelled)
        base += frames
        progress(min(1, Double(base) / total))
    }
    return DebleedOutputs(files: files, skipped: skipped)
}

/// The marks and the block energies of one direction (`BleedCanceller.direction`).
private typealias DirectionResult = (marks: [Bool], energy: [Float])

/// The scratch paths of the output and the estimate of direction `direction` of run `index`.
private func directionPaths(_ scratch: URL, index: Int, direction: Int) -> (error: String, estimate: String) {
    let name = "run-\(index)-direction-\(direction)"
    return (scratch.appending(path: "\(name)-e.f32").path, scratch.appending(path: "\(name)-y.f32").path)
}

/// The `count` directions of `run` as the iterations of `concurrentPerform`. Each iteration opens
/// its own mic take file, its own read of the stitched reference, and its own scratch files.
/// `progress` gets the frames of all directions done.
private func directions(
    _ run: DebleedReference.Run, frames: Int, of session: Session, in package: URL, scratch: URL, index: Int,
    count: Int, speech: [Bool], isCancelled: @escaping @Sendable () -> Bool,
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
            let take = try DebleedReference.open([mic], session, package: package)[mic]!
            let paths = directionPaths(scratch, index: index, direction: direction)
            let (reference, error, estimate): (BleedScratchFile, BleedScratchFile, BleedScratchFile)
            do throws(BleedScratchFault) {
                reference = try BleedScratchFile(path: referencePath, creating: false)
                error = try BleedScratchFile(path: paths.error, creating: true)
                estimate = try BleedScratchFile(path: paths.estimate, creating: true)
            } catch {
                throw DebleedReference.scratchError(error, scratch)
            }
            var output = BleedFileScratch(error: error, estimate: estimate)
            var counted = 0
            let result = BleedCanceller.direction(
                backward: direction == 1, mic: BleedTakeSpan(file: take, start: 0, frames: frames),
                reference: reference, parameters: parameters, speech: speech, scratch: &output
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
            if let code = reference.readFault { throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code) }
            if take.readFault { throw .sourceUnreadable(file: take.path, errno: EIO) }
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

/// The block choice of the directions of `run` and the suppressor, streamed into a mono 32-bit
/// float WAV of the run output. `isCancelled` is read before each block.
private func suppress(
    _ run: DebleedReference.Run, frames: Int, results: [DirectionResult], parameters: BleedCanceller.Parameters,
    decibels: Int, scratch: URL, index: Int, isCancelled: () -> Bool
) throws(ClipRenderError) -> URL {
    var scratches: [BleedFileScratch] = []
    do throws(BleedScratchFault) {
        for direction in results.indices {
            let paths = directionPaths(scratch, index: index, direction: direction)
            scratches.append(
                BleedFileScratch(
                    error: try BleedScratchFile(path: paths.error, creating: false),
                    estimate: try BleedScratchFile(path: paths.estimate, creating: false)))
        }
    } catch {
        throw DebleedReference.scratchError(error, scratch)
    }
    let url = scratch.appending(path: "run-\(index).wav")
    let name = scratch.lastPathComponent
    guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(parameters.sampleRate), channels: 1),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(parameters.blockSize))
    else { throw .engine(status: kAudio_MemFullError) }
    var fault: ClipRenderError?
    do {
        // The file closes when the value goes, at the end of this scope.
        let file = try AVAudioFile(
            forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let write = { (samples: UnsafeBufferPointer<Float>) in
            guard fault == nil else { return }
            buffer.floatChannelData![0].update(from: samples.baseAddress!, count: samples.count)
            buffer.frameLength = AVAudioFrameCount(samples.count)
            do { try file.write(from: buffer) } catch {
                fault = .write(file: name, errno: posixCode(of: error) ?? EIO)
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
    } catch {
        throw .write(file: name, errno: posixCode(of: error) ?? EIO)
    }
    if let fault { throw fault }
    if let code = scratches.lazy.compactMap(\.readFault).first {
        throw .sourceUnreadable(file: name, errno: code)
    }
    return url
}
