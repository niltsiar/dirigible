import AVFoundation
import DirigibleCore
import Foundation

/// The inputs of a debleed analysis (decision 0087 choice 3): the reference track, its take files,
/// the session rate, and each clip of the request in timeline order with its file and its frames in
/// its take file. A file never changes under its ID, so a declip level file stands for its samples.
/// The Strength is not an input.
struct DebleedKey: Hashable, Sendable {
    struct Clip: Hashable, Sendable {
        let id: ClipID
        let file: FileID
        let root: FileID
        let span: Range<Int>
    }

    /// A render entry of a level under the debleed level: `request` on `clips`.
    struct Below: Hashable, Sendable {
        let clips: [ClipID]
        let request: ClipRenderRequest
    }

    let reference: TrackID
    let files: [FileID]
    let rate: Int
    let clips: [Clip]
    /// The entries of the levels under the debleed level, bottom first, that a Preview job renders
    /// before the analysis. A render renders them itself, so its keys have none.
    let below: [Below]

    init(_ clips: [ClipID], _ debleed: Debleed, in session: Session, below: [Below] = []) {
        self.below = below
        let placed = clips.compactMap { session.clip($0)?.clip }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        self.clips = placed.map { clip in
            let root = session.root(of: clip.file)
            let start = (clip.offset + root.offset).count
            return Clip(id: clip.id, file: clip.file, root: root.file, span: start..<start + clip.length.count)
        }
        (reference, files, rate) = (debleed.reference, debleed.files, session.sampleRate)
    }
}

/// The steps of a debleed level in a Preview window, in their order. The analysis: the lag of each
/// segment pair, the drift passes of each pair with a lag, and the canceller directions of each
/// channel. Then `reduce`: the suppressor pass that makes the run outputs at the Strength.
public enum DebleedStep: Comparable, Hashable, Sendable { case lag, drift, directions, reduce }

/// The step of a running debleed level, and the fraction that is done: of the whole analysis in
/// the analysis steps, and of the run outputs pass in `reduce`.
public struct DebleedProgress: Hashable, Sendable {
    public let step: DebleedStep
    public let fraction: Double
}

/// The marks and the block energies of one direction (`BleedCanceller.direction`).
typealias DebleedDirectionResult = (marks: [Bool], energy: [Float])

/// The part of a debleed level that the Strength does not change (decision 0087 choice 3): the
/// alignment of every segment pair, and both directions of each channel of each mic take file with
/// a pair that renders. Its files stay in `folder` until the owner removes the folder, so `outputs`
/// can run at another Strength with no canceller pass.
package struct DebleedAnalysis: Sendable {
    /// A mic take file with a pair that renders.
    struct Run: Sendable {
        let mic: FileID
        let frames: Int
        /// The stitched reference in `folder`.
        let reference: String
        /// The results of the directions of each channel.
        let channels: [[DebleedDirectionResult]]
        /// Each clip file of the run, with the take file frame at its frame 0.
        let files: [FileID: Int]
    }

    let key: DebleedKey
    let folder: URL
    let runs: [Run]
    /// The clips that keep their file, with the reason.
    let skipped: [ClipID: DebleedSkip]
    /// The session that a Preview job analysed after it rendered the levels under the debleed level:
    /// their new files are in `Clips/` of `folder`, not in the pool. Nil when no level is under it.
    var rendered: Session?

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// The run output of each clip file at a Strength of `decibels`: the block choice and the
    /// suppressor of each channel, then one WAV of all channels for each run, in new files of
    /// `folder`. `isCancelled` is read before each block, and `progress` gets the part done after it.
    /// A throw unlinks each file that the call made.
    func outputs(
        decibels: Int, progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool
    ) throws(ClipRenderError) -> [FileID: DebleedOutput] {
        let tag = UUID().uuidString
        let total = Double(max(1, runs.reduce(0) { $0 + $1.frames * $1.channels.count }))
        var (files, done, made) = ([FileID: DebleedOutput](), 0, [String]())
        do throws(ClipRenderError) {
            for (index, run) in runs.enumerated() {
                let parameters = BleedCanceller.Parameters(sampleRate: key.rate)
                var outputs: [BleedScratchFile] = []
                for (channel, results) in run.channels.enumerated() {
                    let output = folder.appending(path: "run-\(index)-channel-\(channel)-\(tag)-out.f32").path
                    made.append(output)
                    outputs.append(
                        try suppress(
                            run, results: results, parameters: parameters, decibels: decibels,
                            name: "run-\(index)-channel-\(channel)", output: output, isCancelled: isCancelled
                        ) { frames in progress(Double(done + min(frames, run.frames)) / total) })
                    done += run.frames
                    progress(Double(done) / total)
                }
                let url = folder.appending(path: "run-\(index)-\(tag).wav")
                made.append(url.path)
                try writeRunOutput(outputs, frames: run.frames, sampleRate: key.rate, to: url, isCancelled: isCancelled)
                for output in outputs { unlink(output.path) }
                for (file, offset) in run.files { files[file] = DebleedOutput(url: url, offset: offset) }
            }
        } catch {
            for path in made { unlink(path) }
            throw error
        }
        return files
    }

    /// The block choice of the directions of the channel run `name` and the suppressor, streamed into
    /// the new scratch file `output` of the channel output. `isCancelled` is read before each block,
    /// and the first cancel or fault ends the stream. `pushed` gets the frames that the suppressor
    /// took after each block.
    private func suppress(
        _ run: Run, results: [DebleedDirectionResult], parameters: BleedCanceller.Parameters, decibels: Int,
        name: String, output: String, isCancelled: () -> Bool, pushed: (Int) -> Void
    ) throws(ClipRenderError) -> BleedScratchFile {
        var scratches: [BleedFileScratch] = []
        let (reference, file): (BleedScratchFile, BleedScratchFile)
        do throws(BleedScratchFault) {
            for direction in results.indices {
                let paths = directionPaths(folder, name: name, direction: direction)
                scratches.append(
                    BleedFileScratch(
                        error: try BleedScratchFile(path: paths.error, creating: false),
                        estimate: try BleedScratchFile(path: paths.estimate, creating: false)))
            }
            reference = try BleedScratchFile(path: run.reference, creating: false)
            file = try BleedScratchFile(path: output, creating: true)
        } catch {
            throw DebleedReference.scratchError(error, folder)
        }
        var fault: ClipRenderError?
        let write = { (samples: UnsafeBufferPointer<Float>) in
            guard fault == nil else { return }
            do throws(BleedScratchFault) { try file.append(samples) } catch {
                fault = DebleedReference.scratchError(error, folder)
            }
        }
        let suppressor = BleedSuppressor(parameters: parameters, strength: decibels, reference: reference)
        let takesBackward =
            results.count == 2
            ? BleedCanceller.takesBackward(forward: results[0], backward: results[1], parameters: parameters)
            : [Bool](repeating: false, count: results[0].energy.count)
        var frames = 0
        BleedCanceller.choose(
            takesBackward, forward: scratches[0], backward: scratches[scratches.count - 1], frames: run.frames,
            parameters: parameters
        ) { error, estimate in
            guard fault == nil else { return false }
            guard !isCancelled() else {
                fault = .cancelled
                return false
            }
            suppressor.push(error: error, estimate: estimate, output: write)
            frames += error.count
            pushed(frames)
            return true
        }
        if let fault { throw fault }
        suppressor.finish(output: write)
        if let fault { throw fault }
        if let code = scratches.lazy.compactMap(\.readFault).first ?? reference.readFault {
            throw .sourceUnreadable(file: folder.lastPathComponent, errno: code)
        }
        return file
    }
}

/// The run output WAV at `url`, open for reading, with the descriptor that the caller closes.
func openRunOutput(_ url: URL) throws(ClipRenderError) -> (descriptor: Int32, file: AVAudioFile) {
    let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { throw .sourceUnreadable(file: url.lastPathComponent, errno: errno) }
    do {
        return (descriptor, try AVAudioFile(forReading: url))
    } catch {
        close(descriptor)
        throw .sourceUnreadable(file: url.lastPathComponent, errno: posixCode(of: error) ?? EIO)
    }
}

/// The scratch paths of the output and the estimate of direction `direction` of the channel run `name`.
func directionPaths(_ scratch: URL, name: String, direction: Int) -> (error: String, estimate: String) {
    let name = "\(name)-direction-\(direction)"
    return (scratch.appending(path: "\(name)-e.f32").path, scratch.appending(path: "\(name)-y.f32").path)
}

/// The channel outputs `outputs` of a run as one 32-bit float WAV of `frames` at `url`.
/// `isCancelled` is read before each block.
private func writeRunOutput(
    _ outputs: [BleedScratchFile], frames: Int, sampleRate: Int, to url: URL, isCancelled: () -> Bool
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
            guard !isCancelled() else { throw CancellationError() }
            let count = min(block, frames - first)
            for (channel, output) in outputs.enumerated() {
                output.read(
                    first..<first + count,
                    into: UnsafeMutableBufferPointer(start: buffer.floatChannelData![channel], count: count))
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
        }
    } catch is CancellationError {
        throw .cancelled
    } catch {
        throw .write(file: name, errno: posixCode(of: error) ?? EIO)
    }
    if let code = outputs.lazy.compactMap(\.readFault).first { throw .sourceUnreadable(file: name, errno: code) }
}
