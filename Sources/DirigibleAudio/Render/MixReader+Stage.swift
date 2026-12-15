import Accelerate
import DirigibleCore
import Foundation

/// The track stage of a reader (decisions 0074 D1, D2, 0083 D2, and 0084 D3): the filter, the kernel
/// caches, and the scratch of one track pass. For a track with a match, the match kernel and its
/// gate; for a track with an EQ, then the EQ kernel; for a track with a compressor, then the
/// detector. One owner, not Sendable: the queue of its reader. `update(_:)` designs kernels and
/// detector parameters; the render only reads them.
final class TrackStage {
    /// The stages that a track plays, in the chain order of 0084 D3. A chain has at least one stage.
    struct Chain {
        let match: MatchFilter.Kernel?
        let eq: MatchFilter.Kernel?
        let compressor: CompressorDetector.Parameters?

        init?(match: MatchFilter.Kernel?, eq: MatchFilter.Kernel?, compressor: CompressorDetector.Parameters?) {
            guard match != nil || eq != nil || compressor != nil else { return nil }
            (self.match, self.eq, self.compressor) = (match, eq, compressor)
        }
    }

    let filter: MatchFilter
    /// The longest output range of one pass.
    let span: Int
    /// The memory M + G of the detector at the stage rate (0084 D2).
    let memory: Int
    /// The frames that a pass reads: the span, the M + G frames of the detector, the EQ history of
    /// L - 1 frames (L at most C), and the match context C on each side.
    let inputCount: Int
    /// The chain of each heard track that the stage plays, in the current session.
    private(set) var chains: [TrackID: Chain] = [:]
    /// At most two designs for each track: the current session first, then the one before it.
    private var matchDesigns: [TrackID: [(key: ThirdOctave.Gains, value: MatchFilter.Kernel)]] = [:]
    /// The same for the EQ, keyed by the EQ value. Nil: the EQ makes no section.
    private var eqDesigns: [TrackID: [(key: TrackEQ, value: MatchFilter.Kernel?)]] = [:]
    /// The gate ramp at a hard edge: 16 ms, one period of the 63 Hz band.
    let hardRamp: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    /// The match output over the input of the EQ pass: the span plus the M + G frames and the EQ
    /// history.
    let filtered: UnsafeMutablePointer<Float>
    let gate: UnsafeMutablePointer<Float>
    /// The output of the filter phase of each channel: the span plus the M + G frames.
    let equalizedLeft: UnsafeMutablePointer<Float>
    let equalizedRight: UnsafeMutablePointer<Float>
    /// The gain of each piece frame from the detector, and the factor after the compressor.
    let gains: UnsafeMutablePointer<Float>
    let post: UnsafeMutablePointer<Float>
    let detectorScratch: CompressorDetector.Scratch

    init(sampleRate: Int, span: Int) {
        filter = MatchFilter(sampleRate: sampleRate)
        self.span = span
        memory = CompressorDetector.memory(sampleRate: sampleRate)
        let context = filter.contextFrames
        inputCount = span + 3 * context + memory
        hardRamp = (sampleRate * 16 + 500) / 1_000
        left = .allocate(capacity: inputCount)
        right = .allocate(capacity: inputCount)
        filtered = .allocate(capacity: span + context + memory)
        gate = .allocate(capacity: span + context + memory)
        equalizedLeft = .allocate(capacity: span + memory)
        equalizedRight = .allocate(capacity: span + memory)
        gains = .allocate(capacity: span)
        post = .allocate(capacity: span)
        detectorScratch = .allocate(sampleRate: sampleRate)
    }

    deinit {
        left.deallocate()
        right.deallocate()
        filtered.deallocate()
        gate.deallocate()
        equalizedLeft.deallocate()
        equalizedRight.deallocate()
        gains.deallocate()
        post.deallocate()
        detectorScratch.deallocate()
    }

    /// True when `track` has a match, an EQ, or a compressor that plays.
    static func plays(_ track: Track) -> Bool {
        (track.match?.plays ?? false) || track.eq.plays || compressor(of: track) != nil
    }

    /// The amount of the compressor of `track` when it plays: nil when it is off or bypassed.
    private static func compressor(of track: Track) -> TrackCompressor.Amount? {
        track.compressor.isBypassed ? nil : track.compressor.amount
    }

    /// Sets the chains of `tracks` and designs each kernel that the caches do not hold. A track whose
    /// EQ makes no section plays only its match.
    func update(_ tracks: [Track]) {
        chains.removeAll(keepingCapacity: true)
        for track in tracks {
            var match: MatchFilter.Kernel?
            if let gains = track.match?.playedGains {
                match = cached(gains, in: &matchDesigns[track.id, default: []]) { filter.kernel(gains) }
            }
            let eq =
                track.eq.plays
                ? cached(track.eq, in: &eqDesigns[track.id, default: []]) { eqKernel(track.eq) } : nil
            let compressor = Self.compressor(of: track).map {
                CompressorDetector.Parameters(curve: $0.curve, sampleRate: filter.sampleRate)
            }
            chains[track.id] = Chain(match: match, eq: eq, compressor: compressor)
        }
    }

    /// The kernel of the impulse response of the sections of `eq`, cut at L; nil with no section.
    private func eqKernel(_ eq: TrackEQ) -> MatchFilter.Kernel? {
        let sections = EQSections(eq, sampleRate: filter.sampleRate)
        guard sections.slots.contains(where: { $0 != nil }) else { return nil }
        return filter.kernel(causal: sections.impulseResponse(context: filter.contextFrames))
    }

    /// The track pass: adds `count` output frames of `chain` to `out[0]` and `out[1]` from `target`.
    /// `left` and `right` hold the `input` frames of the piece, with the `lead` frames of the
    /// detector, the EQ history, and the match context of the chain. The gate holds the frames of the
    /// match output, and `post` the factor after the compressor. Returns the largest e of the piece,
    /// 0 with no compressor.
    func play(
        input: Int, through chain: Chain, lead: Int, count: Int,
        into out: UnsafePointer<UnsafeMutablePointer<Float>>, at target: Int
    ) -> Float {
        guard let compressor = chain.compressor else {
            for channel in 0..<2 {
                let scratch = channel == 0 ? left : right
                filterPhase(
                    UnsafeBufferPointer(start: scratch, count: input), through: chain, count: count,
                    into: out[channel] + target)
            }
            return 0
        }
        let frames = lead + count
        let detectorLeft = detectorInput(
            UnsafeBufferPointer(start: left, count: input), through: chain, count: frames, into: equalizedLeft)
        let detectorRight = detectorInput(
            UnsafeBufferPointer(start: right, count: input), through: chain, count: frames, into: equalizedRight)
        return compress(
            detectorLeft, detectorRight, with: compressor, lead: lead, count: count, into: out, at: target)
    }

    /// The filter phase of one channel of a compressed chain: the match, the gate, and the EQ of
    /// `chain` over `input`, as `count` frames in `output`. A chain with neither gives `input`.
    private func detectorInput(
        _ input: UnsafeBufferPointer<Float>, through chain: Chain, count: Int, into output: UnsafeMutablePointer<Float>
    ) -> UnsafePointer<Float> {
        var source = input
        if let match = chain.match {
            let frames = input.count - (match.length - 1)
            filter.filter(input, through: match, into: UnsafeMutableBufferPointer(start: filtered, count: frames))
            let gated = chain.eq == nil ? output : filtered
            vDSP_vmul(filtered, 1, gate, 1, gated, 1, vDSP_Length(frames))
            source = UnsafeBufferPointer(start: gated, count: frames)
        }
        guard let eq = chain.eq else { return source.baseAddress! }
        equalize(source, through: eq, count: count, into: output)
        return UnsafePointer(output)
    }

    /// The filter phase of one channel: the match, the gate, and the EQ of `chain` over `input`,
    /// added to `count` frames of `destination`.
    private func filterPhase(
        _ input: UnsafeBufferPointer<Float>, through chain: Chain, count: Int,
        into destination: UnsafeMutablePointer<Float>
    ) {
        guard let match = chain.match else {
            if let eq = chain.eq { addEqualized(input, through: eq, count: count, into: destination) }
            return
        }
        let frames = input.count - (match.length - 1)
        filter.filter(input, through: match, into: UnsafeMutableBufferPointer(start: filtered, count: frames))
        guard let eq = chain.eq else {
            vDSP_vma(filtered, 1, gate, 1, destination, 1, destination, 1, vDSP_Length(count))
            return
        }
        vDSP_vmul(filtered, 1, gate, 1, filtered, 1, vDSP_Length(frames))
        addEqualized(
            UnsafeBufferPointer(start: filtered, count: frames), through: eq, count: count, into: destination)
    }

    private func addEqualized(
        _ input: UnsafeBufferPointer<Float>, through eq: MatchFilter.Kernel, count: Int,
        into destination: UnsafeMutablePointer<Float>
    ) {
        equalize(input, through: eq, count: count, into: equalizedLeft)
        vDSP_vadd(equalizedLeft, 1, destination, 1, destination, 1, vDSP_Length(count))
    }

    /// Writes the EQ pass of `input` to `count` frames of `output`. An output frame whose L input
    /// frames are all 0 is 0: the FFT leaves rounding there, and the ring of a clip must end in
    /// digital silence.
    private func equalize(
        _ input: UnsafeBufferPointer<Float>, through eq: MatchFilter.Kernel, count: Int,
        into output: UnsafeMutablePointer<Float>
    ) {
        filter.filter(input, through: eq, into: UnsafeMutableBufferPointer(start: output, count: count))
        // The last input frame with a value that is not 0, at or before the newest frame of output frame n.
        var (last, next) = (-1, 0)
        for frame in 0..<count {
            while next < frame + eq.length {
                if input[next] != 0 { last = next }
                next += 1
            }
            if last < frame { output[frame] = 0 }
        }
    }

    /// Fills `gate` for the frames `start ..< start + count` from the clip extents of `clips` (in
    /// start order): 1 in an extent, and outside each edge a raised cosine from 1 at the edge to 0
    /// at the ramp length R from it. R is the longer of `hardRamp` and the fade of that edge, at most
    /// the context. Clips that touch or overlap make one extent; where two ramps meet, the larger
    /// value holds. False when the gate is 0 at each frame.
    func fillGate(_ clips: [SoundingClip], from start: Int, count: Int) -> Bool {
        gate.update(repeating: 0, count: count)
        var open = false
        var extent: (start: Int, end: Int, rampIn: Int, rampOut: Int)?
        for sounding in clips {
            let clip = sounding.clip
            let (first, end) = (clip.start.count, clip.end.count)
            let (rampIn, rampOut) = (ramp(clip.fades.fadeIn), ramp(clip.fades.fadeOut))
            if let current = extent, first <= current.end {
                if end >= current.end { extent = (current.start, end, current.rampIn, rampOut) }
            } else {
                if let current = extent { open = add(current, from: start, count: count) || open }
                extent = (first, end, rampIn, rampOut)
            }
        }
        if let extent { open = add(extent, from: start, count: count) || open }
        return open
    }

    private func ramp(_ fade: Frames) -> Int { min(max(hardRamp, fade.count), filter.contextFrames) }

    private func add(_ extent: (start: Int, end: Int, rampIn: Int, rampOut: Int), from start: Int, count: Int)
        -> Bool
    {
        let low = max(start, extent.start - extent.rampIn + 1)
        let high = min(start + count, extent.end + extent.rampOut - 1)
        guard low < high else { return false }
        for frame in low..<high {
            let (distance, length) =
                frame < extent.start
                ? (extent.start - frame, extent.rampIn)
                : frame >= extent.end ? (frame - extent.end + 1, extent.rampOut) : (0, 1)
            let value = distance == 0 ? 1 : Float(0.5 * (1 + cos(Double.pi * Double(distance) / Double(length))))
            gate[frame - start] = max(gate[frame - start], value)
        }
        return true
    }
}

/// The value of `key` in `entries`, the current session first: a hit moves to the front, and a miss
/// designs the value and drops the third entry, so a crossfade back to the session before designs
/// nothing (0074 D2).
private func cached<Key: Equatable, Value>(
    _ key: Key, in entries: inout [(key: Key, value: Value)], design: () -> Value
) -> Value {
    if let index = entries.firstIndex(where: { $0.key == key }) {
        entries.insert(entries.remove(at: index), at: 0)
    } else {
        entries.insert((key, design()), at: 0)
        if entries.count > 2 { entries.removeLast() }
    }
    return entries[0].value
}

extension MixReader {
    /// Adds `track` through its stage chain to `out` over `range` (0074 D1, D2; 0083 D2; 0084 D3):
    /// for each piece of at most the span, the track over the piece, the frames of the detector
    /// before it, the L - 1 frames of EQ history before those, and the match context on each side
    /// (zeros before frame 0) go into the stage scratch and through the chain into the mix. With a
    /// match, the gate covers the input of the EQ pass. A piece with no clip extent within its ramps,
    /// or with no clip in its window, reads nothing. Returns the largest e of the pieces (0084 D8).
    func renderStaged(
        _ track: Track, through chain: TrackStage.Chain, of stage: TrackStage, _ range: Range<Frames>,
        into out: UnsafePointer<UnsafeMutablePointer<Float>>
    ) -> Float {
        let context = chain.match?.lead ?? 0
        let history = (chain.eq?.length ?? 1) - 1
        var (start, largest) = (range.lowerBound.count, Float(0))
        while start < range.upperBound.count {
            let end = min(start + stage.span, range.upperBound.count)
            let lead = chain.compressor == nil ? 0 : stage.detectorLead(before: start)
            // The input of the EQ pass is `frames` frames from `first`; the match pass adds the context.
            let (count, first) = (end - start, start - lead - history)
            let frames = count + lead + history
            let read = Frames(max(0, first - context))..<Frames(end + context)
            let clips = track.clips.sounding(in: read)
            let open = chain.match == nil ? !clips.isEmpty : stage.fillGate(clips, from: first, count: frames)
            if open {
                let (input, skip) = (frames + 2 * context, read.lowerBound.count - (first - context))
                stage.left.update(repeating: 0, count: input)
                stage.right.update(repeating: 0, count: input)
                if chain.compressor == nil {
                    add(track, clips, read, into: stage.left + skip, stage.right + skip)
                } else {
                    let post = stage.postFactors(Frames(start)..<Frames(end))
                    add(track, clips, read, into: stage.left + skip, stage.right + skip, after: post)
                    stage.finishPost(count: count, trackGain: track.gain)
                }
                let piece = stage.play(
                    input: input, through: chain, lead: lead, count: count, into: out,
                    at: start - range.lowerBound.count)
                largest = max(largest, piece)
            }
            start = end
        }
        return largest
    }
}
