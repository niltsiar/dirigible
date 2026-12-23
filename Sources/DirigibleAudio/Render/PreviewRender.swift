import AVFoundation
import Accelerate
import DirigibleCore
import Foundation

/// What the effect preview loops: the render of the window, or the sound that the render removes.
public enum Listen: Hashable, Sendable { case result, removedSound }

/// The two loops of a window, each in two channels: a mono window plays in both.
struct PreviewAudio: Sendable {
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
    guard let file = session.files[window.file] else { throw .session(.unknownFile(window.file)) }
    guard isDownloaded(package.appending(path: poolFileName(file, in: package).name)) else {
        throw .notDownloaded(file: file.path)
    }
    let channels = file.layout.channelCount
    let rate = Double(session.sampleRate)
    let opened: (descriptor: Int32, file: AVAudioFile, url: URL)
    do throws(ImportError) {
        opened = try openPoolAudio(file, in: package)
    } catch {
        throw ClipRenderError(error, source: file.path)
    }
    defer { close(opened.descriptor) }
    let span = AVAudioFramePosition(window.span.lowerBound.count)..<AVAudioFramePosition(window.span.upperBound.count)
    let format = opened.file.processingFormat
    let count = Int(span.upperBound - span.lowerBound)
    let read = span.lowerBound..<span.upperBound + AVAudioFramePosition(window.tail)
    let stem = URL(filePath: file.path).deletingPathExtension().lastPathComponent
    guard Int(format.channelCount) == channels, format.sampleRate == rate, opened.file.length >= read.upperBound,
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
    else { throw .sourceUnreadable(file: file.path, errno: EIO) }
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
    // One read can give fewer frames than it asks for, as the first read of a file can.
    opened.file.framePosition = span.lowerBound
    while Int(input.frameLength) < count {
        guard let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: input.frameCapacity - input.frameLength)
        else { throw .engine(status: kAudio_MemFullError) }
        do { try opened.file.read(into: part, frameCount: part.frameCapacity) } catch {
            throw .sourceUnreadable(file: file.path, errno: ioErrno(of: error, file: opened.descriptor) ?? EIO)
        }
        guard part.frameLength > 0 else { break }
        append(part, to: input)
    }
    guard let below, Int(below.frameLength) == count + window.tail, Int(input.frameLength) == count else {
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

/// Appends the frames of `buffer` to `output`. The render gives at most the frames of its span.
private func append(_ buffer: AVAudioPCMBuffer, to output: AVAudioPCMBuffer) {
    let (at, frames) = (Int(output.frameLength), Int(buffer.frameLength))
    for channel in 0..<Int(output.format.channelCount) {
        (output.floatChannelData![channel] + at).update(from: buffer.floatChannelData![channel], count: frames)
    }
    output.frameLength += AVAudioFrameCount(frames)
}
