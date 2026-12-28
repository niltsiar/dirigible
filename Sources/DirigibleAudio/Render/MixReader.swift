import AVFoundation
import Accelerate
import DirigibleCore

/// Renders the mix of a session (decision 0016): stereo float32, non-interleaved, at the session
/// rate. Clip gain plus track gain in dB is one linear factor, times the fade factor of decision
/// 0035 of the sounding clip of the lane, whose fades hold its crossfades with the curve of each
/// edge (decision 0036), times the factor of the gain layers of the clip: its envelope (decision
/// 0060) and its ride. A mono clip goes to both channels, a stereo clip left to left and right to
/// right (0007), and each channel gets the pan factor of the track (decision 0085 D3); at the
/// center pan no path multiplies by a pan factor. It reads only the heard tracks of its track
/// set: muted and unsoloed tracks are out (decision 0039). Where no clip or no media is, the mix
/// is silence. One owner, not Sendable: the Player or the command-line render. It keeps at most
/// `openLimit` files open and closes the least recently used one, so a session with many files
/// does not use up the descriptors of the process.
/// Each read stops at the real length of the file (probe E6c). A heard track with a voice match
/// that is not bypassed, an EQ that is not flat or bypassed, or a de-ess, a compressor, or a noise
/// gate that is not off or bypassed plays through the track stage of decisions 0074, 0083, 0084,
/// 0086, and 0088 (`MixReader+Stage.swift`). For a track with a de-ess, a compressor, or a noise
/// gate, the clip gain and the fade factor go into the stage, and the track gain, the gain layers,
/// and the pan multiply its output (0084 D3, 0086). Each channel scales the unscaled factors by its
/// own pan factor, never by a ratio of the two sides, so the far side of a hard pan is 0 and finite.
final class MixReader {
    /// A calibration knob: the process limit is 256 descriptors by default.
    static let openLimit = 32

    /// Setting it designs the kernels of the matches and the EQs that the caches do not hold (0074 D2,
    /// 0083 D2).
    var session: Session {
        didSet { updateStage() }
    }
    /// The longest range that the track stage renders in one pass; a longer render runs in pieces.
    let span: Int
    /// The track stage, made at the first session with a heard track that it plays.
    private(set) var trackStage: TrackStage?
    /// The faults of the files that this reader opened or read.
    private(set) var faults: [FileID: MediaFault] = [:]
    /// The largest reduction e in dB of each heard compressed track over the piece frames of the last
    /// render (0084 D8).
    private(set) var reductions: [TrackID: Float] = [:]
    /// The largest de-ess cut in dB of each heard de-essed track over the piece frames of the last
    /// render (decision 0086).
    private(set) var deessReductions: [TrackID: Float] = [:]
    /// The largest noise gate cut in dB of each heard gated track over the piece frames (decision 0088).
    private(set) var gateReductions: [TrackID: Float] = [:]
    /// The largest level in dB that the noise gate of each of these tracks compared, with no value for
    /// digital silence.
    private(set) var gateLevels: [TrackID: Float] = [:]
    /// The last open that failed because the process had no free descriptor. The mix of that
    /// file is silence, so a render must fail.
    private(set) var openError: POSIXError?
    /// The package path. The Player sets it to the path that the lock holds at each refill.
    var package: URL
    /// The track set of the mix. Nil: every track. `Session.heardTracks(in:)` then leaves out the
    /// tracks that are not heard.
    let tracks: Set<TrackID>?
    /// The open files, the most recently used last.
    private var files: [(id: FileID, file: AVAudioFile)] = []
    /// The files that did not open. They hold no descriptor.
    private var failed: Set<FileID> = []
    private var scratch: [AVAudioFormat: AVAudioPCMBuffer] = [:]
    /// The gain factors of one clip part, the fade factors of a part with gain layers and a fade,
    /// and the scratch of the second layer. Each grows only for a longer part.
    private var factors: [Float] = []
    private var fadeFactors: [Float] = []
    private var layerFactors: [Float] = []
    /// Opens a pool file. Tests give one that throws EMFILE.
    private let openFile: MediaOpen

    /// `span` is the longest range that the owner renders: the stage scratch holds it.
    init(
        package: URL, session: Session, tracks: Set<TrackID>? = nil, open: @escaping MediaOpen = openMedia,
        span: Int = 1 << 16
    ) {
        self.session = session
        self.package = package
        self.tracks = tracks
        self.span = span
        openFile = open
        updateStage()
    }

    /// Sets `buffer.frameLength` to the range length. `buffer` is stereo float32 and holds the range.
    func render(_ range: Range<Frames>, into buffer: AVAudioPCMBuffer) {
        let count = range.upperBound.count - range.lowerBound.count
        buffer.frameLength = AVAudioFrameCount(count)
        let out = buffer.floatChannelData!
        for channel in 0..<2 { out[channel].update(repeating: 0, count: count) }
        reductions.removeAll(keepingCapacity: true)
        deessReductions.removeAll(keepingCapacity: true)
        gateReductions.removeAll(keepingCapacity: true)
        gateLevels.removeAll(keepingCapacity: true)
        for track in session.heardTracks(in: tracks) {
            if let trackStage, let chain = trackStage.chains[track.id] {
                let largest = renderStaged(track, through: chain, of: trackStage, range, into: out)
                if chain.dynamics?.compressor != nil { reductions[track.id] = largest.compression }
                if chain.deess != nil { deessReductions[track.id] = largest.deess }
                if chain.dynamics?.noiseGate != nil {
                    gateReductions[track.id] = largest.gate
                    gateLevels[track.id] = CompressorDetector.decibels(ofLevel: largest.level)
                }
            } else {
                add(track, track.clips.sounding(in: range), range, into: out[0], out[1])
            }
        }
    }

    /// Adds the sounding parts of `clips` of `track` in `range` to `left` and `right`, whose frame 0
    /// is the range start. With `post` (a compressed track), each part gets only its clip gain and
    /// fade factor, and its fade weights and layer factors go to `post`.
    func add(
        _ track: Track, _ clips: [SoundingClip], _ range: Range<Frames>, into left: UnsafeMutablePointer<Float>,
        _ right: UnsafeMutablePointer<Float>, after post: PostFactors? = nil
    ) {
        let pan = post == nil ? track.panFactors : nil
        for sounding in clips {
            let clip = sounding.clip
            let part = max(clip.start, range.lowerBound)..<min(clip.end, range.upperBound)
            if let post { addLayers(sounding, part, to: post) }
            guard let read = read(clip.file, from: clip.offset + (part.lowerBound - clip.start), part) else {
                continue
            }
            let decibels = clip.gain.dB + (post == nil ? track.gain.dB : 0)
            let gain = Float(pow(10, decibels / 20))
            let target = part.lowerBound.count - range.lowerBound.count
            let count = Int(read.frameLength)
            let frames = vDSP_Length(count)
            let last = Int(read.format.channelCount) - 1
            // The clip frame of the part start. A part with no frame in a fade and no point in
            // either gain layer keeps the one-gain path.
            let first = part.lowerBound - clip.start
            let faded = clip.fades.fadeIn > first || clip.fades.fadeOut > clip.length - first - Frames(count)
            let enveloped = clip.hasLayers && post == nil
            if faded || enveloped {
                if factors.count < count { factors = [Float](repeating: 0, count: count) }
                if faded, enveloped, fadeFactors.count < count { fadeFactors = [Float](repeating: 0, count: count) }
                if enveloped, layerFactors.count < count { layerFactors = [Float](repeating: 0, count: count) }
                factors.withUnsafeMutableBufferPointer { all in
                    let factors = UnsafeMutableBufferPointer(rebasing: all[..<count])
                    guard enveloped else {
                        gainFactors(
                            clip.fades, curves: sounding.curves, length: clip.length, from: first, gain: gain,
                            into: factors)
                        return
                    }
                    layerFactors.withUnsafeMutableBufferPointer { all in
                        envelopeFactors(
                            [clip.envelope, clip.ride], from: clip.offset + first, decibels: decibels,
                            into: factors, scratch: UnsafeMutableBufferPointer(rebasing: all[..<count]))
                    }
                    guard faded else { return }
                    fadeFactors.withUnsafeMutableBufferPointer { all in
                        let fades = UnsafeMutableBufferPointer(rebasing: all[..<count])
                        gainFactors(
                            clip.fades, curves: sounding.curves, length: clip.length, from: first, gain: 1,
                            into: fades)
                        vDSP_vmul(factors.baseAddress!, 1, fades.baseAddress!, 1, factors.baseAddress!, 1, frames)
                    }
                }
            }
            if pan != nil, faded || enveloped, fadeFactors.count < count {
                fadeFactors = [Float](repeating: 0, count: count)
            }
            for channel in 0..<2 {
                let source = read.floatChannelData![min(channel, last)]
                let destination = (channel == 0 ? left : right) + target
                let side = pan.map { channel == 0 ? $0.left : $0.right }
                if faded || enveloped {
                    guard let side else {
                        vDSP_vma(source, 1, factors, 1, destination, 1, destination, 1, frames)
                        continue
                    }
                    var factor = Float(side)
                    vDSP_vsmul(factors, 1, &factor, &fadeFactors, 1, frames)
                    vDSP_vma(source, 1, fadeFactors, 1, destination, 1, destination, 1, frames)
                } else {
                    var level = side.map { Float(pow(10, decibels / 20) * $0) } ?? gain
                    vDSP_vsma(source, 1, &level, destination, 1, destination, 1, frames)
                }
            }
        }
    }

    /// Adds the fade weight of each frame of `part` in the piece of `post` to `post.weights`, and the
    /// weight times the factor of the gain layers of the clip to `post.layers` (0084 D3).
    private func addLayers(_ sounding: SoundingClip, _ part: Range<Frames>, to post: PostFactors) {
        let clip = sounding.clip
        let (low, high) = (max(part.lowerBound, post.piece.lowerBound), min(part.upperBound, post.piece.upperBound))
        guard low < high else { return }
        let (count, first) = (high.count - low.count, low - clip.start)
        let (frames, target) = (vDSP_Length(count), low.count - post.piece.lowerBound.count)
        let (weights, layers) = (post.weights + target, post.layers + target)
        fadeFactors.withUnsafeMutableBufferPointer { all in
            let fades = UnsafeMutableBufferPointer(rebasing: all[..<count])
            gainFactors(clip.fades, curves: sounding.curves, length: clip.length, from: first, gain: 1, into: fades)
            vDSP_vadd(fades.baseAddress!, 1, weights, 1, weights, 1, frames)
            guard clip.hasLayers else {
                vDSP_vadd(fades.baseAddress!, 1, layers, 1, layers, 1, frames)
                return
            }
            factors.withUnsafeMutableBufferPointer { all in
                let factors = UnsafeMutableBufferPointer(rebasing: all[..<count])
                layerFactors.withUnsafeMutableBufferPointer { scratch in
                    envelopeFactors(
                        [clip.envelope, clip.ride], from: clip.offset + first, decibels: 0, into: factors,
                        scratch: UnsafeMutableBufferPointer(rebasing: scratch[..<count]))
                }
                vDSP_vma(fades.baseAddress!, 1, factors.baseAddress!, 1, layers, 1, layers, 1, frames)
            }
        }
    }

    /// Makes the stage at the first heard track that it plays, gives it those tracks of the session,
    /// and sizes the gain factors for the longest stage part, so a render allocates nothing for the
    /// stage.
    private func updateStage() {
        let staged = session.heardTracks(in: tracks).filter(TrackStage.plays)
        guard !staged.isEmpty || trackStage != nil else { return }
        let stage = trackStage ?? TrackStage(sampleRate: session.sampleRate, span: span)
        trackStage = stage
        stage.update(staged)
        let count = stage.inputCount
        guard !staged.isEmpty else { return }
        if factors.count < count { factors = [Float](repeating: 0, count: count) }
        if fadeFactors.count < count { fadeFactors = [Float](repeating: 0, count: count) }
        if layerFactors.count < count { layerFactors = [Float](repeating: 0, count: count) }
    }

    /// The frames of `file` from `start` for the length of `part`, up to the real end of the file.
    /// Nil when the file gives none; a read error marks the file `.unreadable`.
    private func read(_ id: FileID, from start: Frames, _ part: Range<Frames>) -> AVAudioPCMBuffer? {
        guard let file = open(id) else { return nil }
        let available = Int(file.length) - start.count
        guard available > 0 else { return nil }
        let count = AVAudioFrameCount(min(part.upperBound.count - part.lowerBound.count, available))
        let format = file.processingFormat
        if scratch[format].map({ $0.frameCapacity < count }) ?? true {
            scratch[format] = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
        }
        guard let buffer = scratch[format] else { return nil }
        do {
            file.framePosition = AVAudioFramePosition(start.count)
            try file.read(into: buffer, frameCount: count)
            return buffer
        } catch {
            faults[id] = .unreadable
            return nil
        }
    }

    private func open(_ id: FileID) -> AVAudioFile? {
        if let index = files.firstIndex(where: { $0.id == id }) {
            let entry = files.remove(at: index)
            files.append(entry)
            return entry.file
        }
        guard !failed.contains(id), let entry = session.files[id] else { return nil }
        do {
            let (file, fault, _) = try openFile(
                entry, package.appending(path: clipsFolderName), session.sampleRate)
            if faults[id] == nil { faults[id] = fault }
            guard let file else {
                failed.insert(id)
                return nil
            }
            if files.count == Self.openLimit { files.removeFirst() }
            files.append((id, file))
            return file
        } catch {
            openError = error
            return nil
        }
    }
}

extension Track {
    /// The pan factor of each channel (decision 0085 D2); nil at the center pan.
    var panFactors: (left: Double, right: Double)? { pan == .center ? nil : pan.factors(for: layout) }
}

/// Fills `factors` with `gain` times the fade factor of the clip frames `from ..< from +
/// factors.count` of a clip of `length` frames, with the curve of each edge (decisions 0035 and
/// 0036). In each fade it ramps the frame index from an `Int` start, then scales it, so no clip
/// frame above 2^24 becomes a Float (probe B1: 1.3e-7 or less). A frame is in at most one fade,
/// because fadeIn + fadeOut <= length.
func gainFactors(
    _ fades: Fades, curves: Fades.Curves, length: Frames, from: Frames, gain: Float,
    into factors: UnsafeMutableBufferPointer<Float>
) {
    guard let base = factors.baseAddress else { return }
    var level = gain
    vDSP_vfill(&level, base, 1, vDSP_Length(factors.count))
    let end = from.count + factors.count
    // The fade-in: index k for the frames from ..< I.
    let inEnd = min(end, fades.fadeIn.count)
    if from.count < inEnd {
        fadeRamp(
            base, count: inEnd - from.count, start: from.count, step: 1, fade: fades.fadeIn, curve: curves.start,
            gain: gain)
    }
    // The fade-out: index N - k, from O down to 1, for the frames N - O ..< N.
    let outStart = max(from.count, length.count - fades.fadeOut.count)
    if outStart < end {
        fadeRamp(
            base + (outStart - from.count), count: end - outStart, start: length.count - outStart, step: -1,
            fade: fades.fadeOut, curve: curves.end, gain: gain)
    }
}

/// Writes gain * sin(pi/2 * index / fade), or gain * index / fade with the linear curve, for
/// index = start, start + step, and so on.
private func fadeRamp(
    _ out: UnsafeMutablePointer<Float>, count: Int, start: Int, step: Float, fade: Frames, curve: Fades.Curve,
    gain: Float
) {
    var (first, step, gain) = (Float(start), step, gain)
    let frames = vDSP_Length(count)
    vDSP_vramp(&first, &step, out, 1, frames)
    switch curve {
    case .sine:
        var scale = Float(Double.pi / 2 / Double(fade.count))
        vDSP_vsmul(out, 1, &scale, out, 1, frames)
        vvsinf(out, out, [Int32(count)])
        vDSP_vsmul(out, 1, &gain, out, 1, frames)
    case .linear:
        var scale = Float(Double(gain) / Double(fade.count))
        vDSP_vsmul(out, 1, &scale, out, 1, frames)
    }
}

/// Fills `factors` with 10^((`decibels` + g) / 20), g the sum of the dB of the `layers` at the file
/// frames `from ..< from + factors.count` (decision 0060). The first layer with a point writes its dB
/// ramp into `factors`, and each other layer with a point adds its ramp through `scratch`, which
/// then holds at least `factors.count` values. Then one `vvexpf` takes all frames.
func envelopeFactors(
    _ layers: [GainEnvelope], from: Frames, decibels: Double, into factors: UnsafeMutableBufferPointer<Float>,
    scratch: UnsafeMutableBufferPointer<Float>
) {
    guard let base = factors.baseAddress else { return }
    let frames = vDSP_Length(factors.count)
    // 10^(dB / 20) is e^(dB x ln(10) / 20).
    let scale = log(10.0) / 20
    var written = false
    for layer in layers where !layer.isEmpty {
        if written {
            decibelRamp(layer, from: from, decibels: 0, scale: scale, into: scratch.baseAddress!, count: factors.count)
            vDSP_vadd(base, 1, scratch.baseAddress!, 1, base, 1, frames)
        } else {
            decibelRamp(layer, from: from, decibels: decibels, scale: scale, into: base, count: factors.count)
            written = true
        }
    }
    if !written {
        var level = Float(decibels * scale)
        vDSP_vfill(&level, base, 1, frames)
    }
    var length = Int32(factors.count)
    vvexpf(base, base, &length)
}

/// Writes (`decibels` + g) x `scale`, g the dB of `envelope`, which has a point, at the file frames
/// `from ..< from + count`. In each run of frames between two points, it computes the dB of the run
/// start in Double and ramps the index from the run start, so no file frame becomes a Float.
private func decibelRamp(
    _ envelope: GainEnvelope, from: Frames, decibels: Double, scale: Double, into base: UnsafeMutablePointer<Float>,
    count: Int
) {
    let (points, start) = (envelope.points, from.count)
    // The first point after the part start, by binary search.
    var (next, high) = (0, points.count)
    while next < high {
        let middle = (next + high) / 2
        if points[middle].frame.count <= start { next = middle + 1 } else { high = middle }
    }
    var done = 0
    while done < count {
        let frame = start + done
        let end = next < points.count ? min(count, points[next].frame.count - start) : count
        let frames = vDSP_Length(end - done)
        if next == 0 || next == points.count {
            // Before the first point or after the last point, the gain holds.
            var level = Float((decibels + points[max(next - 1, 0)].gain.dB) * scale)
            vDSP_vfill(&level, base + done, 1, frames)
        } else {
            let (a, b) = (points[next - 1], points[next])
            let slope = (b.gain.dB - a.gain.dB) / Double((b.frame - a.frame).count)
            var (zero, one) = (Float(0), Float(1))
            var step = Float(slope * scale)
            var level = Float((decibels + a.gain.dB + slope * Double(frame - a.frame.count)) * scale)
            vDSP_vramp(&zero, &one, base + done, 1, frames)
            vDSP_vsmsa(base + done, 1, &step, &level, base + done, 1, frames)
        }
        done = end
        next += 1
    }
}
