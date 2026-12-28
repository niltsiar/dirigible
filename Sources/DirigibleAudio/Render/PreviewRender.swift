import AVFoundation
import Accelerate
import DirigibleCore
import Foundation

/// What the effect preview loops: the current file of the clip, the render of the window, or the sound
/// that the render removes.
public enum Listen: Hashable, Sendable { case before, result, removedSound }

/// The loops of a window, each in two channels: a mono window plays in both.
struct PreviewAudio: Sendable {
    /// The `beforeAudio` of the window. `renderPreview` leaves it empty.
    var before: [[Float]] = []
    let result: [[Float]]
    let removed: [[Float]]
    /// The measure of the de-clip that the render used, for the caller to keep.
    var measure: RepairMeasure?
}

/// Renders `window` of `session` in `package` into memory (decision 0054): a new chain for each
/// level, bottom first, the lowest on the window of the file and each other one on the output of
/// the level below. The Result drops the lead-in. The Removed Sound is the aligned input (with a
/// de-ess, its `allpassSum`) minus the Result over its scale s1: what the effects changed, at the
/// input scale. It writes no file, and it blocks: never call it on the main actor. A window file
/// that is not on this Mac refuses with `notDownloaded` before any read. `readFault` runs at the
/// block reads of the window file, by its stem (tests only). A window with a `measure` runs step 2
/// of `RepairSetup` on its clip run, for the de-clip alone, unless `kept` holds the measure: its s1
/// leaves out the overshoot of a high-pass after the de-clip (a gap of the render scale only,
/// decision 0064 D9), and a rumble step reads only the window. Every block of every level is checked
/// for a non-finite sample before the audio is given. `addedStage` runs after the post-stages of the
/// last level (tests only). A lowest debleed level reads the window from the run output of the
/// window file in `debleeded`, as the render reads its run.
func renderPreview(
    _ window: PreviewWindow, of session: Session, in package: URL, readFault: ReadFault?,
    isDownloaded: (URL) -> Bool = sourceIsDownloaded, kept: RepairMeasure? = nil,
    debleeded: [FileID: DebleedOutput] = [:], addedStage: (any RenderStage)? = nil, isCancelled: () -> Bool
) throws(ClipRenderError) -> PreviewAudio {
    let end = window.span.upperBound + Frames(window.tail)
    let (file, opened) = try openPreviewFile(
        window.file, to: end, of: session, in: package, isDownloaded: isDownloaded)
    defer { close(opened.descriptor) }
    let channels = file.layout.channelCount
    let rate = Double(session.sampleRate)
    let format = opened.file.processingFormat
    let count = (window.span.upperBound - window.span.lowerBound).count
    let read = AVAudioFramePosition(window.span.lowerBound.count)..<AVAudioFramePosition(end.count)
    let stem = URL(filePath: file.path).deletingPathExtension().lastPathComponent
    var (below, measure, scale): (AVAudioPCMBuffer?, RepairMeasure?, Float) = (nil, kept, 1)
    for (index, level) in window.levels.enumerated() {
        var setup: RepairSetup
        if index == 0, let key = window.measure, let declip = level.treatment.declip {
            try RepairSetup.check(level.treatment, rate: Int(rate))
            if measure == nil {
                let run =
                    AVAudioFramePosition(key.run.lowerBound.count)..<AVAudioFramePosition(key.run.upperBound.count)
                measure = try repairSetup(
                    span: run, of: opened.file, descriptor: opened.descriptor, treatment: Treatment(.declip(declip)),
                    file: file.path, stem: stem, readFault: readFault, isCancelled: isCancelled
                ).measure
            }
            setup = try .measured(measure!, level.treatment, rate: rate, channels: channels)
        } else {
            setup = try .unmeasured(level.treatment, rate: rate, channels: channels)
        }
        if index == window.levels.count - 1, let addedStage { setup.post.append(addedStage) }
        scale *= setup.scale
        let run = index == 0 ? debleeded[window.file] : nil
        let chain =
            run == nil
            ? try EffectChain(
                level.treatment, scale: setup.scale, rate: rate, channels: channels, component: .soundIsolation,
                repair: setup)
            : try EffectChain(scale: setup.scale, rate: rate, channels: channels)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count + window.tail))
        else { throw .engine(status: kAudio_MemFullError) }
        let sink = { (buffer: AVAudioPCMBuffer) throws(ClipRenderError) in
            try RepairSetup.checkFinite(buffer, file: file.path)
            append(buffer, to: output)
        }
        if let below {
            _ = try chain.render(below, into: sink, isCancelled: isCancelled)
        } else if let run {
            let source = try openRunOutput(run.url)
            defer { close(source.descriptor) }
            let start = AVAudioFramePosition(run.offset)
            _ = try chain.render(
                source.file, descriptor: source.descriptor, span: start + read.lowerBound..<start + read.upperBound,
                into: sink, file: file.path, stem: stem, readFault: readFault, isCancelled: isCancelled,
                rendered: { _ in })
        } else {
            _ = try chain.render(
                opened.file, descriptor: opened.descriptor, span: read, into: sink, file: file.path, stem: stem,
                readFault: readFault, isCancelled: isCancelled, rendered: { _ in })
        }
        below = output
    }
    let input = try readFrames(window.span, of: opened, path: file.path)
    guard let below, Int(below.frameLength) == count + window.tail else {
        throw .sourceUnreadable(file: file.path, errno: EIO)
    }
    let frames = count - window.leadIn
    let deess = window.levels.lazy.compactMap(\.treatment.deess).first
    let reference = deess.map { allpassSum(input.samples(), hertz: $0.hertz, rate: rate) } ?? input.samples()
    var (result, removed): ([[Float]], [[Float]]) = ([], [])
    for channel in 0..<2 {
        let from = min(channel, channels - 1)
        let rendered = UnsafeBufferPointer(start: below.floatChannelData![from] + window.leadIn, count: frames)
        result.append(Array(rendered))
        removed.append(vDSP.subtract(reference[from][window.leadIn...], vDSP.divide(rendered, scale)))
    }
    return PreviewAudio(result: result, removed: removed, measure: window.measure == nil ? nil : measure)
}

/// The sound Before: `window` in the current file of the clip (`placed`), in two channels. `session`
/// and `package` are those of the clip, not the scratch ones of a debleed job.
func beforeAudio(
    _ window: PreviewWindow, of session: Session, in package: URL, isDownloaded: (URL) -> Bool
) throws(ClipRenderError) -> [[Float]] {
    let span = window.placed.span
    let (file, opened) = try openPreviewFile(
        window.placed.file, to: span.upperBound, of: session, in: package, isDownloaded: isDownloaded)
    defer { close(opened.descriptor) }
    let samples = try readFrames(span, of: opened, path: file.path).samples()
    return [samples[0], samples[samples.count - 1]]
}

/// Opens the pool file `id` of `session` for a read that ends at `end`. The caller closes the
/// descriptor.
private func openPreviewFile(
    _ id: FileID, to end: Frames, of session: Session, in package: URL, isDownloaded: (URL) -> Bool
) throws(ClipRenderError) -> (file: AudioFile, opened: (descriptor: Int32, file: AVAudioFile, url: URL)) {
    guard let file = session.files[id] else { throw .session(.unknownFile(id)) }
    guard isDownloaded(package.appending(path: poolFileName(file, in: package).name)) else {
        throw .notDownloaded(file: file.path)
    }
    let opened: (descriptor: Int32, file: AVAudioFile, url: URL)
    do throws(ImportError) {
        opened = try openPoolAudio(file, in: package)
    } catch {
        throw ClipRenderError(error, source: file.path)
    }
    let format = opened.file.processingFormat
    guard Int(format.channelCount) == file.layout.channelCount, format.sampleRate == Double(session.sampleRate),
        opened.file.length >= AVAudioFramePosition(end.count)
    else {
        close(opened.descriptor)
        throw .sourceUnreadable(file: file.path, errno: EIO)
    }
    return (file, opened)
}

/// The frames `span` of the file `opened`, whose path for errors is `path`. One read can give fewer
/// frames than it asks for, as the first read of a file can.
private func readFrames(
    _ span: Range<Frames>, of opened: (descriptor: Int32, file: AVAudioFile, url: URL), path: String
) throws(ClipRenderError) -> AVAudioPCMBuffer {
    let format = opened.file.processingFormat
    let count = AVAudioFrameCount((span.upperBound - span.lowerBound).count)
    guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
        throw .engine(status: kAudio_MemFullError)
    }
    opened.file.framePosition = AVAudioFramePosition(span.lowerBound.count)
    while input.frameLength < count {
        guard let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count - input.frameLength)
        else { throw .engine(status: kAudio_MemFullError) }
        do { try opened.file.read(into: part, frameCount: part.frameCapacity) } catch {
            throw .sourceUnreadable(file: path, errno: ioErrno(of: error, file: opened.descriptor) ?? EIO)
        }
        guard part.frameLength > 0 else { throw .sourceUnreadable(file: path, errno: EIO) }
        append(part, to: input)
    }
    return input
}

/// Appends the frames of `buffer` to `output`. The render gives at most the frames of its span.
private func append(_ buffer: AVAudioPCMBuffer, to output: AVAudioPCMBuffer) {
    let (at, frames) = (Int(output.frameLength), Int(buffer.frameLength))
    for channel in 0..<Int(output.format.channelCount) {
        (output.floatChannelData![channel] + at).update(from: buffer.floatChannelData![channel], count: frames)
    }
    output.frameLength += AVAudioFrameCount(frames)
}
