import Accelerate
import DirigibleCore
import Foundation

/// The track stage of a reader (decisions 0074 D1, D2 and 0083 D2): the filter, the kernel caches,
/// and the scratch of one track pass. For a track with a match, the match kernel and its gate; for a
/// track with an EQ, then the EQ kernel. One owner, not Sendable: the queue of its reader.
/// `update(_:)` designs kernels; the render only reads them.
final class TrackStage {
    /// The kernels that a track plays, in the chain order of 0083 D3.
    enum Kernels {
        case match(MatchFilter.Kernel)
        case eq(MatchFilter.Kernel)
        case matchAndEQ(match: MatchFilter.Kernel, eq: MatchFilter.Kernel)

        var match: MatchFilter.Kernel? {
            switch self {
            case .match(let match), .matchAndEQ(let match, _): match
            case .eq: nil
            }
        }

        var eq: MatchFilter.Kernel? {
            switch self {
            case .eq(let eq), .matchAndEQ(_, let eq): eq
            case .match: nil
            }
        }
    }

    let filter: MatchFilter
    /// The longest output range of one pass.
    let span: Int
    /// The frames that a pass reads: the span, the EQ history of L - 1 frames (L at most C), and the
    /// match context C on each side.
    let inputCount: Int
    /// The kernels of each heard track that the stage plays, in the current session.
    private(set) var kernels: [TrackID: Kernels] = [:]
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

    /// True when `track` has a match that is not bypassed, or an EQ that is not flat or bypassed.
    static func plays(_ track: Track) -> Bool {
        (track.match.map { !$0.isBypassed } ?? false) || equalizes(track)
    }

    private static func equalizes(_ track: Track) -> Bool { !track.eq.isBypassed && track.eq != .flat }

    /// Sets the kernels of `tracks` and designs each one that the caches do not hold. A track whose
    /// EQ makes no section plays only its match.
    func update(_ tracks: [Track]) {
        kernels.removeAll(keepingCapacity: true)
        for track in tracks {
            var match: MatchFilter.Kernel?
            if let voice = track.match, !voice.isBypassed {
                let gains = voice.gains(at: voice.amount)
                match = cached(gains, in: &matchDesigns[track.id, default: []]) { filter.kernel(gains) }
            }
            let eq =
                Self.equalizes(track)
                ? cached(track.eq, in: &eqDesigns[track.id, default: []]) { eqKernel(track.eq) } : nil
            switch (match, eq) {
            case (let match?, let eq?): kernels[track.id] = .matchAndEQ(match: match, eq: eq)
            case (let match?, nil): kernels[track.id] = .match(match)
            case (nil, let eq?): kernels[track.id] = .eq(eq)
            case (nil, nil): break
            }
        }
    }

    /// The kernel of the impulse response of the sections of `eq`, cut at L; nil with no section.
    private func eqKernel(_ eq: TrackEQ) -> MatchFilter.Kernel? {
        let sections = EQSections(eq, sampleRate: filter.sampleRate)
        guard sections.slots.contains(where: { $0 != nil }) else { return nil }
        return filter.kernel(causal: sections.impulseResponse(context: filter.contextFrames))
    }

    /// Adds `count` output frames of `kernels` to `destination` from `input`, which holds the EQ
    /// history and the match context of the kernels. The gate holds the frames of the match output.
    func play(
        _ input: UnsafeBufferPointer<Float>, through kernels: Kernels, count: Int,
        into destination: UnsafeMutablePointer<Float>
    ) {
        switch kernels {
        case .match(let match):
            filter.filter(input, through: match, into: UnsafeMutableBufferPointer(start: filtered, count: count))
            vDSP_vma(filtered, 1, gate, 1, destination, 1, destination, 1, vDSP_Length(count))
        case .eq(let eq):
            equalize(input, through: eq, count: count, into: destination)
        case .matchAndEQ(let match, let eq):
            let frames = input.count - (match.length - 1)
            filter.filter(input, through: match, into: UnsafeMutableBufferPointer(start: filtered, count: frames))
            vDSP_vmul(filtered, 1, gate, 1, filtered, 1, vDSP_Length(frames))
            equalize(UnsafeBufferPointer(start: filtered, count: frames), through: eq, count: count, into: destination)
        }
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
    /// Adds `track` through its stage kernels to `out` over `range` (0074 D1, D2; 0083 D2): for each
    /// piece of at most the span, the track over the piece, the L - 1 frames of EQ history before it,
    /// and the match context on each side (zeros before frame 0) go into the stage scratch and
    /// through the kernels into the mix. With a match, the gate covers the input of the EQ pass. A
    /// piece with no clip extent within its ramps, or with no clip in its window, reads nothing.
    func renderStaged(
        _ track: Track, through kernels: TrackStage.Kernels, of stage: TrackStage, _ range: Range<Frames>,
        into out: UnsafePointer<UnsafeMutablePointer<Float>>
    ) {
        let context = kernels.match?.lead ?? 0
        let history = (kernels.eq?.length ?? 1) - 1
        var start = range.lowerBound.count
        while start < range.upperBound.count {
            let end = min(start + stage.span, range.upperBound.count)
            // The input of the EQ pass is `frames` frames from `first`; the match pass adds the context.
            let (count, first) = (end - start, start - history)
            let frames = count + history
            let read = Frames(max(0, first - context))..<Frames(end + context)
            let clips = track.clips.sounding(in: read)
            let open = kernels.match == nil ? !clips.isEmpty : stage.fillGate(clips, from: first, count: frames)
            if open {
                let (input, skip) = (frames + 2 * context, read.lowerBound.count - (first - context))
                stage.left.update(repeating: 0, count: input)
                stage.right.update(repeating: 0, count: input)
                add(track, clips, read, into: stage.left + skip, stage.right + skip)
                let target = start - range.lowerBound.count
                for channel in 0..<2 {
                    let scratch = channel == 0 ? stage.left : stage.right
                    stage.play(
                        UnsafeBufferPointer(start: scratch, count: input), through: kernels, count: count,
                        into: out[channel] + target)
                }
            }
            start = end
        }
    }
}
