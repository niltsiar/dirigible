import AVFoundation
import Accelerate
import DirigibleCore

/// The loudness of the frames `offset ..< offset + length` of the file of a clip with its envelope
/// and its ride, as the mix plays them, without the clip gain. It opens the file with `openMedia`
/// and reads 65 536 frames at a time.
/// - `.missing` and `.unreadable` give an empty `Loudness` and the fault.
/// - `.short` gives the loudness of the clip frames inside the file and the fault.
/// - A rate that the meter refuses gives an empty `Loudness` and no fault.
/// - A read error in the loop, or a NaN or an infinity, gives an empty `Loudness` and `.unreadable`.
/// It reads the disk, so never call it on the main actor. It throws when the process has no free
/// descriptor (EMFILE or ENFILE), as `checkMedia`, and ECANCELED when `isCancelled`, read before
/// each block, gives true. `progress` gets the clip frames done after each block.
public func clipLoudness(
    _ clip: Clip, in session: Session, package: URL, progress: (Int) -> Void = { _ in },
    isCancelled: () -> Bool = { false }
) throws(POSIXError) -> (loudness: Loudness, fault: MediaFault?) {
    try clipLoudness(clip, in: session, package: package, progress: progress, isCancelled: isCancelled) {
        try $0.read(into: $1, frameCount: $2)
    }
}

/// The loudness of each clip of `clips`, in order (decision 0049). It reads `isCancelled` before
/// the first `progress`. The fraction of `progress` is the frames done over the frames of all
/// clips, so it grows in one count over the clips.
public func clipsLoudness(
    _ clips: [Clip], in session: Session, package: URL, progress: (Double) -> Void = { _ in },
    isCancelled: () -> Bool = { false }
) throws(POSIXError) -> [(loudness: Loudness, fault: MediaFault?)] {
    if isCancelled() { throw POSIXError(.ECANCELED) }
    progress(0)
    let total = Double(max(1, clips.reduce(0) { $0 + $1.length.count }))
    var done = 0
    var measured: [(loudness: Loudness, fault: MediaFault?)] = []
    for clip in clips {
        let before = done
        measured.append(
            try clipLoudness(
                clip, in: session, package: package, progress: { progress(Double(before + $0) / total) },
                isCancelled: isCancelled))
        done += clip.length.count
        progress(Double(done) / total)
    }
    return measured
}

/// `clipLoudness` with the read of one block as a parameter, so that a test can give a read that
/// fails.
func clipLoudness(
    _ clip: Clip, in session: Session, package: URL, progress: (Int) -> Void = { _ in },
    isCancelled: () -> Bool = { false }, read: (AVAudioFile, AVAudioPCMBuffer, AVAudioFrameCount) throws -> Void
) throws(POSIXError) -> (loudness: Loudness, fault: MediaFault?) {
    let (heard, _, fault) = try clipReadings(
        clip, in: session, package: package, progress: progress, isCancelled: isCancelled, read: read)
    return (heard, fault)
}

/// The two readings of `clip` without the clip gain, from one read of its frames, with the faults
/// of `clipLoudness`: heard has the envelope and the ride, ridden has the ride and no envelope.
/// With no envelope point, one meter gives both.
func clipReadings(
    _ clip: Clip, in session: Session, package: URL, progress: (Int) -> Void, isCancelled: () -> Bool,
    read: (AVAudioFile, AVAudioPCMBuffer, AVAudioFrameCount) throws -> Void
) throws(POSIXError) -> (heard: Loudness, ridden: Loudness, fault: MediaFault?) {
    let heard = [clip.envelope, clip.ride]
    let (meters, fault) = try meterRead(
        clip.file, frames: clip.offset..<(clip.offset + clip.length), in: session, package: package, keepsSteps: false,
        layers: clip.envelope.isEmpty ? [heard] : [heard, [clip.ride]], progress: progress,
        isCancelled: isCancelled, read: read)
    let readings = meters?.map { $0.result() } ?? []
    let first = readings.first ?? Loudness(blocks: [])
    return (first, readings.last ?? first, fault)
}

/// The frames `frames` of the pool file `file` through one new `LoudnessMeter` for each list of
/// `layers`, in blocks of 65 536 frames: the block read of `clipLoudness`. Each meter gets each
/// block with the gain of the layers of its list at the file frames of the block (decision 0060);
/// a list with no point gives the raw block. The meters are nil for a missing file, a file that
/// does not open, a failed read, and (with no fault) a rate that the meter refuses. A short file
/// gives the meters of its frames inside `frames` and `.short`; a NaN or an infinity gives the
/// meters and `.unreadable`. The throws and `progress` (the frames done) are those of
/// `clipLoudness`.
func meterRead(
    _ file: FileID, frames: Range<Frames>, in session: Session, package: URL, keepsSteps: Bool,
    layers: [[GainEnvelope]] = [[]], progress: (Int) -> Void, isCancelled: () -> Bool,
    read: (AVAudioFile, AVAudioPCMBuffer, AVAudioFrameCount) throws -> Void
) throws(POSIXError) -> (meters: [LoudnessMeter]?, fault: MediaFault?) {
    guard let entry = session.files[file] else { return (nil, .missing) }
    let opened = try openMedia(entry, in: package.appending(path: clipsFolderName), rate: session.sampleRate)
    guard let audio = opened.file else { return (nil, opened.fault) }
    guard let meter = LoudnessMeter(sampleRate: session.sampleRate, layout: entry.layout, keepsSteps: keepsSteps)
    else { return (nil, nil) }
    var meters = Array(repeating: meter, count: layers.count)
    let scaling = layers.map { $0.contains { !$0.isEmpty } }
    let scales = scaling.contains(true)
    // With no point in any list, the loop never writes `scaled`.
    guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 65_536),
        let scaled = scales ? AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 65_536) : buffer
    else { return (nil, .unreadable) }
    let factors = UnsafeMutableBufferPointer<Float>.allocate(capacity: scales ? 65_536 : 0)
    let scratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: scales ? 65_536 : 0)
    defer {
        factors.deallocate()
        scratch.deallocate()
    }
    // A short file ends the range at its last frame.
    let end = min(frames.upperBound.count, Int(audio.length))
    var position = frames.lowerBound.count
    audio.framePosition = AVAudioFramePosition(position)
    while position < end {
        if isCancelled() { throw POSIXError(.ECANCELED) }
        do { try read(audio, buffer, AVAudioFrameCount(min(65_536, end - position))) } catch {
            return (nil, .unreadable)
        }
        // No frames before the end: stop, so that the loop cannot run forever.
        guard buffer.frameLength > 0 else { return (nil, .unreadable) }
        let count = Int(buffer.frameLength)
        for index in layers.indices {
            guard scaling[index], let raw = buffer.floatChannelData, let out = scaled.floatChannelData else {
                meters[index].feed(buffer)
                continue
            }
            let block = UnsafeMutableBufferPointer(rebasing: factors[..<count])
            envelopeFactors(layers[index], from: Frames(position), decibels: 0, into: block, scratch: scratch)
            for channel in 0..<Int(buffer.format.channelCount) {
                vDSP_vmul(raw[channel], 1, factors.baseAddress!, 1, out[channel], 1, vDSP_Length(count))
            }
            scaled.frameLength = buffer.frameLength
            meters[index].feed(scaled)
        }
        position += count
        progress(position - frames.lowerBound.count)
    }
    return (meters, meters.contains { $0.nonFinite } ? .unreadable : opened.fault)
}
