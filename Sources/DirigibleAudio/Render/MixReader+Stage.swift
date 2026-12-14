import Accelerate
import DirigibleCore
import Foundation

/// The track stage of a reader (decisions 0074 D1, D2 and 0083 D2): the filter, the kernel caches,
/// and the scratch of one track pass. For a track with a match, the match kernel and its gate; for a
/// track with an EQ, then the EQ kernel. One owner, not Sendable: the queue of its reader.
/// `update(_:)` designs kernels; the render only reads them.
final class TrackStage {
    /// The stages that a track plays, in the chain order of 0083 D3. A chain has at least one stage.
    struct Chain {
        let match: MatchFilter.Kernel?
        let eq: MatchFilter.Kernel?

        init?(match: MatchFilter.Kernel?, eq: MatchFilter.Kernel?) {
            guard match != nil || eq != nil else { return nil }
            (self.match, self.eq) = (match, eq)
        }
    }

    let filter: MatchFilter
    /// The longest output range of one pass.
    let span: Int
    /// The frames that a pass reads: the span, the EQ history of L - 1 frames (L at most C), and the
    /// match context C on each side.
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
    /// The match output over the input of the EQ pass: the span plus the EQ history.
    let filtered: UnsafeMutablePointer<Float>
    let gate: UnsafeMutablePointer<Float>
    let equalized: UnsafeMutablePointer<Float>

    init(sampleRate: Int, span: Int) {
        filter = MatchFilter(sampleRate: sampleRate)
        self.span = span
        let context = filter.contextFrames
        inputCount = span + 3 * context
        hardRamp = (sampleRate * 16 + 500) / 1_000
        left = .allocate(capacity: inputCount)
        right = .allocate(capacity: inputCount)
        filtered = .allocate(capacity: span + context)
        gate = .allocate(capacity: span + context)
        equalized = .allocate(capacity: span)
    }

    deinit {
        left.deallocate()
        right.deallocate()
        filtered.deallocate()
        gate.deallocate()
        equalized.deallocate()
    }

    /// True when `track` has a match or an EQ that plays.
    static func plays(_ track: Track) -> Bool { (track.match?.plays ?? false) || track.eq.plays }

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
            chains[track.id] = Chain(match: match, eq: eq)
        }
    }

    /// The kernel of the impulse response of the sections of `eq`, cut at L; nil with no section.
    private func eqKernel(_ eq: TrackEQ) -> MatchFilter.Kernel? {
        let sections = EQSections(eq, sampleRate: filter.sampleRate)
        guard sections.slots.contains(where: { $0 != nil }) else { return nil }
        return filter.kernel(causal: sections.impulseResponse(context: filter.contextFrames))
    }

    /// The track pass: adds `count` output frames of `chain` to `out[0]` and `out[1]` from `target`.
    /// `left` and `right` hold the `input` frames of the piece, with the EQ history and the match
    /// context of the chain. The gate holds the frames of the match output.
    func play(
        input: Int, through chain: Chain, count: Int, into out: UnsafePointer<UnsafeMutablePointer<Float>>,
        at target: Int
    ) {
        for channel in 0..<2 {
            let scratch = channel == 0 ? left : right
            filterPhase(
                UnsafeBufferPointer(start: scratch, count: input), through: chain, count: count,
                into: out[channel] + target)
        }
    }

    /// The filter phase of one channel: the match, the gate, and the EQ of `chain` over `input`,
    /// added to `count` frames of `destination`.
    private func filterPhase(
        _ input: UnsafeBufferPointer<Float>, through chain: Chain, count: Int,
        into destination: UnsafeMutablePointer<Float>
    ) {
        guard let match = chain.match else {
            if let eq = chain.eq { equalize(input, through: eq, count: count, into: destination) }
            return
        }
        let frames = input.count - (match.length - 1)
        filter.filter(input, through: match, into: UnsafeMutableBufferPointer(start: filtered, count: frames))
        guard let eq = chain.eq else {
            vDSP_vma(filtered, 1, gate, 1, destination, 1, destination, 1, vDSP_Length(count))
            return
        }
        vDSP_vmul(filtered, 1, gate, 1, filtered, 1, vDSP_Length(frames))
        equalize(UnsafeBufferPointer(start: filtered, count: frames), through: eq, count: count, into: destination)
    }

    /// Adds the EQ pass of `input` to `destination`. An output frame whose L input frames are all 0
    /// is 0: the FFT leaves rounding there, and the ring of a clip must end in digital silence.
    private func equalize(
        _ input: UnsafeBufferPointer<Float>, through eq: MatchFilter.Kernel, count: Int,
        into destination: UnsafeMutablePointer<Float>
    ) {
        filter.filter(input, through: eq, into: UnsafeMutableBufferPointer(start: equalized, count: count))
        // The last input frame with a value that is not 0, at or before the newest frame of output frame n.
        var (last, next) = (-1, 0)
        for frame in 0..<count {
            while next < frame + eq.length {
                if input[next] != 0 { last = next }
                next += 1
            }
            if last < frame { equalized[frame] = 0 }
        }
        vDSP_vadd(equalized, 1, destination, 1, destination, 1, vDSP_Length(count))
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
    /// Adds `track` through its stage chain to `out` over `range` (0074 D1, D2; 0083 D2): for each
    /// piece of at most the span, the track over the piece, the L - 1 frames of EQ history before it,
    /// and the match context on each side (zeros before frame 0) go into the stage scratch and
    /// through the chain into the mix. With a match, the gate covers the input of the EQ pass. A
    /// piece with no clip extent within its ramps, or with no clip in its window, reads nothing.
    func renderStaged(
        _ track: Track, through chain: TrackStage.Chain, of stage: TrackStage, _ range: Range<Frames>,
        into out: UnsafePointer<UnsafeMutablePointer<Float>>
    ) {
        let context = chain.match?.lead ?? 0
        let history = (chain.eq?.length ?? 1) - 1
        var start = range.lowerBound.count
        while start < range.upperBound.count {
            let end = min(start + stage.span, range.upperBound.count)
            // The input of the EQ pass is `frames` frames from `first`; the match pass adds the context.
            let (count, first) = (end - start, start - history)
            let frames = count + history
            let read = Frames(max(0, first - context))..<Frames(end + context)
            let clips = track.clips.sounding(in: read)
            let open = chain.match == nil ? !clips.isEmpty : stage.fillGate(clips, from: first, count: frames)
            if open {
                let (input, skip) = (frames + 2 * context, read.lowerBound.count - (first - context))
                stage.left.update(repeating: 0, count: input)
                stage.right.update(repeating: 0, count: input)
                add(track, clips, read, into: stage.left + skip, stage.right + skip)
                stage.play(
                    input: input, through: chain, count: count, into: out, at: start - range.lowerBound.count)
            }
            start = end
        }
    }
}
