import Atomics
import AudioToolbox
import CoreAudio

/// One value of the push that moves linearly to its target over a fixed frame count: the gain or
/// the wet of a track. Frame `k` of a ramp plays `start + step * k`, so no rounding error adds up
/// over the ramp.
struct ListenRamp {
    var applied: Float = 0
    var target: Float = 0
    var start: Float = 0
    var step: Float = 0
    var elapsed = 0
    var length = 0

    var remaining: Int { length - elapsed }
    /// The value is 0 and stays 0.
    var isZero: Bool { applied == 0 && target == 0 }

    /// Starts a ramp of `frames` frames from the applied value when `target` is new.
    mutating func aim(at target: Float, frames: Int) {
        guard target != self.target else { return }
        self.target = target
        start = applied
        step = (target - applied) / Float(frames)
        elapsed = 0
        length = frames
    }

    /// Moves one frame and gives the applied value of that frame.
    @inline(__always) mutating func next() -> Float {
        guard elapsed < length else { return applied }
        elapsed += 1
        applied = elapsed == length ? target : start + step * Float(elapsed)
        return applied
    }
}

/// The push state of one mix entry index: the gain ramp of each side, the wet ramp, the generation
/// of the track that the state belongs to, the mask of the slots that the push plays, the detector
/// parameters that it plays (a compressor part, a noise gate part, or both), the detector state with
/// the next frame of its box ring, and the de-ess that it plays (decision 0086), with the scratch
/// of the index. Each detector start sets the state. Only the push reads or writes it.
struct ListenPushEntry {
    var leftGain = ListenRamp()
    var rightGain = ListenRamp()
    var wet = ListenRamp()
    var generation: UInt32 = 0
    var mask: UInt32 = 0
    var dynamics: CompressorDetector.Parameters?
    var detector = CompressorDetector.State(phase: 0, previousGain: 0, gain: 0)
    var slot = 0
    var deess: DeEssDetector?

    /// Moves the gain ramp of each side one frame and gives the applied gain of each side.
    @inline(__always) mutating func nextGains() -> (left: Float, right: Float) { (leftGain.next(), rightGain.next()) }
}

/// One device channel of the buffer list of a push: its first sample and the distance between its
/// samples. No samples: the list of the push does not have the channel.
struct ListenSource {
    var samples: UnsafePointer<Float>?
    var stride: Int
}

// MARK: Real-time path: pointer math, adds, atomic loads and stores, and the vForce and vDSP calls
// of the detector only.

extension ListenRing {
    /// Adds each track of the mix to the left and the right sum at the gain of that side, then clips
    /// each frame of the sum to [-1, 1] (decisions 0044 and 0085 D6). Each side ramps and multiplies
    /// by its own gain, never by a ratio of the other side. A track with a wet over 0 plays its
    /// input through the sections of its match and its EQ, crossfaded with the dry input by the
    /// wet. A new generation at an index starts at gains of 0, a wet of 0, and a section state of
    /// 0. The push plays its own copy of the coefficients of each track, and the mask of that copy.
    /// A new mask of the entry ramps the wet to 0 with the old mask and copy (decision 0083 D5).
    /// The first push that starts at a wet of 0 sets the state to 0, takes the new mask and its
    /// coefficients, and ramps the wet to 1, or keeps it at 0 for mask 0. With the same mask, each
    /// push takes the new coefficients and keeps the state. While the wet and its target are 0, the
    /// push skips the sections and sets their state to 0. The sections run also at a gain of 0, so
    /// an unmute has no cold start. A compressor runs on the output of the sections, before the wet
    /// crossfade and the side gains, so its detector hears the track before the pan (decision 0084
    /// D5, 0085 D6). A compressor or a noise gate that enters or leaves, also while the other part
    /// stays, and new box and hold lengths, are a stage change as a new mask is, and the detector
    /// starts from zero state; new parameters with the same parts and lengths play from the next push
    /// with the detector state kept (decision 0088). A de-ess runs on the same section output, and
    /// the detector gain multiplies its output (decision 0086). A
    /// de-ess that enters or leaves, and a new split or box, are a stage change; a new cut plays
    /// from the next push with the de-ess state kept. The push reads
    /// the input buffer list and never writes it, because the take writer IOProc copies the same
    /// list: the sections run on a copy in the scratch. It reads no channel by a track channel
    /// number: it finds the channels of the list of this call, buffer by buffer, so a track channel
    /// that the list does not have adds nothing, and a device channel over 64 adds nothing.
    /// Each track adds its own samples, so two tracks on one channel play it twice. A full ring
    /// drops the whole push.
    static func push(_ storage: UnsafeMutablePointer<Storage>, _ input: UnsafePointer<AudioBufferList>) {
        let count = Int(input.pointee.mNumberBuffers)
        // The buffers start one AudioBuffer before the end of the list type, as in
        // UnsafeMutableAudioBufferListPointer, but with no bounds check: the count is the HAL's.
        let buffers = UnsafeRawPointer(input + 1).assumingMemoryBound(to: AudioBuffer.self) - 1
        var frames = Int.max
        for index in 0..<count where buffers[index].mData != nil && buffers[index].mNumberChannels > 0 {
            frames = min(frames, Int(buffers[index].mDataByteSize) / (4 * Int(buffers[index].mNumberChannels)))
        }
        guard frames != .max, frames > 0 else { return }
        // One field at a time: a copy of `storage.pointee` reads `rule`, which the render writes.
        storage.pointee.lastPush.store(frames, ordering: .relaxed)
        let head = storage.pointee.head.load(ordering: .relaxed)
        guard frames <= capacity - (head - storage.pointee.tail.load(ordering: .acquiring)) else {
            storage.pointee.dropped.wrappingIncrement(ordering: .relaxed)
            return
        }
        let (left, right) = (storage.pointee.left, storage.pointee.right)
        let mask = capacity - 1
        for frame in 0..<frames {
            left[(head + frame) & mask] = 0
            right[(head + frame) & mask] = 0
        }
        let reader = storage.pointee.mixReader!
        let sources = reader.pointee.sources
        findSources(of: buffers, count: count, into: sources)
        let entries = ListenMixReader.front(of: reader, state: storage.pointee.mixState)
        let ramp = storage.pointee.rampFrames.load(ordering: .relaxed)
        for index in 0..<ListenMix.capacity where entries[index].generation != 0 {
            let entry = entries[index]
            let track = reader.pointee.pushed + index
            let state = reader.pointee.states + index * ListenEQ.stateCount
            if track.pointee.generation != entry.generation {
                track.pointee = ListenPushEntry(generation: entry.generation)
                state.update(repeating: 0, count: ListenEQ.stateCount)
            }
            track.pointee.leftGain.aim(at: entry.leftGain, frames: ramp)
            track.pointee.rightGain.aim(at: entry.rightGain, frames: ramp)
            let silent = track.pointee.leftGain.isZero && track.pointee.rightGain.isZero
            let played = reader.pointee.played + index * ListenMix.cascadeValues
            let detector = reader.pointee.detectors[index]
            let stageChange =
                track.pointee.mask != entry.mask || !sameParts(track.pointee.dynamics, entry.dynamics)
                || !sameSplit(track.pointee.deess?.parameters, entry.deess)
            if stageChange && track.pointee.wet.applied != 0 {
                track.pointee.wet.aim(at: 0, frames: ramp)
            } else {
                if stageChange {
                    state.update(repeating: 0, count: ListenEQ.stateCount)
                    if let dynamics = entry.dynamics {
                        track.pointee.detector = CompressorDetector.start(dynamics, detector)
                        track.pointee.slot = 0
                    }
                    track.pointee.deess = entry.deess.map {
                        DeEssDetector(parameters: $0, scratch: reader.pointee.deessScratch[index])
                    }
                } else if let deess = entry.deess {
                    track.pointee.deess?.changeCut(to: deess)
                }
                track.pointee.mask = entry.mask
                track.pointee.dynamics = entry.dynamics
                let coefficients = ListenMixReader.coefficients(of: reader, index: index)
                played.update(from: coefficients, count: ListenMix.cascadeValues)
                let dry = entry.mask == 0 && entry.dynamics == nil && entry.deess == nil
                track.pointee.wet.aim(at: dry ? 0 : 1, frames: ramp)
            }
            let sides = Sides(
                left: sources[Int(entry.left)], right: sources[Int(entry.right)], leftSum: left, rightSum: right,
                head: head)
            var largest: Largest = (nil, nil, nil)
            if track.pointee.wet.applied == 0 && track.pointee.wet.target == 0 {
                state.update(repeating: 0, count: ListenEQ.stateCount)
                add(track, sides, frames: frames)
            } else {
                let cascade = Cascade(
                    coefficients: played, mask: track.pointee.mask, state: state, scratch: reader.pointee.scratch,
                    stereo: entry.left != entry.right, detector: detector, samples: reader.pointee.deessSamples,
                    gains: reader.pointee.deessGains)
                largest = addMatched(track, sides, cascade, frames: frames)
                if silent { largest = (nil, nil, nil) }
            }
            store(largest.compression, entry.generation, at: reader.pointee.meters + index)
            store(largest.deess, entry.generation, at: reader.pointee.deessMeters + index)
            store(largest.gate, entry.generation, at: reader.pointee.gateMeters + index)
        }
        // Gains up to the fader top and tracks that add up can pass full scale: the headphones
        // get at most full scale.
        for frame in 0..<frames {
            let index = (head + frame) & mask
            left[index] = min(max(left[index], -1), 1)
            right[index] = min(max(right[index], -1), 1)
        }
        storage.pointee.head.store(head + frames, ordering: .releasing)
    }

    /// The source channel and the ring frames of each side of one track in one push.
    private struct Sides {
        let left: ListenSource
        let right: ListenSource
        let leftSum: UnsafeMutablePointer<Float>
        let rightSum: UnsafeMutablePointer<Float>
        let head: Int

        @inline(__always) func add(frame: Int, gains: (left: Float, right: Float)) {
            let index = (head + frame) & (ListenRing.capacity - 1)
            if let samples = left.samples { leftSum[index] += gains.left * samples[frame * left.stride] }
            if let samples = right.samples { rightSum[index] += gains.right * samples[frame * right.stride] }
        }

        /// Adds frame `frame` at the gain of each side, `wet` of the way from the input to `matched`.
        @inline(__always) func add(
            frame: Int, gains: (left: Float, right: Float), wet: Double, matched: (left: Double, right: Double)
        ) {
            let index = (head + frame) & (ListenRing.capacity - 1)
            if let samples = left.samples {
                let dry = Double(samples[frame * left.stride])
                leftSum[index] += Float(Double(gains.left) * (dry + wet * (matched.left - dry)))
            }
            if let samples = right.samples {
                let dry = Double(samples[frame * right.stride])
                rightSum[index] += Float(Double(gains.right) * (dry + wet * (matched.right - dry)))
            }
        }

        /// Copies `count` frames from frame `first` of the left side into `leftCopy`, and of the
        /// right side into `rightCopy` when it is not nil. A side that the list does not have
        /// gives zeros.
        func copy(
            from first: Int, count: Int, into leftCopy: UnsafeMutablePointer<Double>,
            _ rightCopy: UnsafeMutablePointer<Double>?
        ) {
            Self.copy(left, from: first, count: count, into: leftCopy)
            if let rightCopy { Self.copy(right, from: first, count: count, into: rightCopy) }
        }

        private static func copy(
            _ source: ListenSource, from first: Int, count: Int, into target: UnsafeMutablePointer<Double>
        ) {
            guard let samples = source.samples else {
                target.update(repeating: 0, count: count)
                return
            }
            for frame in 0..<count { target[frame] = Double(samples[(first + frame) * source.stride]) }
        }
    }

    /// The coefficients, the mask, and the state of the sections of one track in one push, the
    /// scratch, whether the track has two channels, the detector scratch of the entry, and the
    /// de-ess samples and gains of a chunk. A mono track runs one chain and adds it to both sides.
    private struct Cascade {
        let coefficients: UnsafePointer<Double>
        let mask: UInt32
        let state: UnsafeMutablePointer<Double>
        let scratch: UnsafeMutablePointer<Double>
        let stereo: Bool
        let detector: CompressorDetector.Scratch
        let samples: UnsafeMutablePointer<Float>
        let gains: UnsafeMutablePointer<Float>

        /// Frame `frame` of the chunk output of each side: the de-essed samples with `deessed`, else
        /// the section output.
        @inline(__always) func output(_ frame: Int, deessed: Bool) -> (left: Double, right: Double) {
            let right = stereo ? ListenEQ.chunkLimit + frame : frame
            return deessed ? (Double(samples[frame]), Double(samples[right])) : (scratch[frame], scratch[right])
        }
    }

    /// True when both are nil, or both have the same parts with the same box and hold lengths.
    private static func sameParts(_ one: CompressorDetector.Parameters?, _ other: CompressorDetector.Parameters?)
        -> Bool
    {
        guard let one, let other else { return one == nil && other == nil }
        return (one.compressor == nil) == (other.compressor == nil)
            && one.noiseGate?.holdCount == other.noiseGate?.holdCount && one.box == other.box
            && one.holdCount == other.holdCount
    }

    /// The largest compressor reduction, de-ess cut, and noise gate cut of one push, in dB: nil for
    /// a part that the push did not play, and for a track at a gain of 0 on both sides.
    private typealias Largest = (compression: Float?, deess: Float?, gate: Float?)

    /// Stores the meter word of `value`: `generation` over the bits of the value, or 0 for none.
    @inline(__always) private static func store(
        _ value: Float?, _ generation: UInt32, at word: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    ) {
        let bits = value.map { UInt64(generation) << 32 | UInt64($0.bitPattern) } ?? 0
        UnsafeAtomic<UInt64>(at: word).store(bits, ordering: .relaxed)
    }

    /// Adds one track. In a ramp, the applied gain of a side moves one step per frame and ends at
    /// the target. A track skips the frames after the ramps only when both sides have a gain of 0.
    private static func add(_ track: UnsafeMutablePointer<ListenPushEntry>, _ sides: Sides, frames: Int) {
        let ramped = min(frames, max(track.pointee.leftGain.remaining, track.pointee.rightGain.remaining))
        for frame in 0..<ramped { sides.add(frame: frame, gains: track.pointee.nextGains()) }
        let gains = (left: track.pointee.leftGain.applied, right: track.pointee.rightGain.applied)
        guard gains.left != 0 || gains.right != 0 else { return }
        for frame in ramped..<frames { sides.add(frame: frame, gains: gains) }
    }

    /// Adds one track through its cascade, in chunks of `ListenEQ.chunkLimit` frames or less. The
    /// applied gains and the applied wet move one step per frame in a ramp. Returns the largest e of
    /// the push with a compressor part, the largest de-ess cut with a de-ess, and the largest noise
    /// gate cut with a noise gate part, each nil with none.
    private static func addMatched(
        _ track: UnsafeMutablePointer<ListenPushEntry>, _ sides: Sides, _ cascade: Cascade, frames: Int
    ) -> Largest {
        let left = cascade.scratch
        let right = cascade.stereo ? cascade.scratch + ListenEQ.chunkLimit : nil
        var (first, largest): (Int, Largest) = (0, (nil, nil, nil))
        while first < frames {
            let count = min(ListenEQ.chunkLimit, frames - first)
            sides.copy(from: first, count: count, into: left, right)
            ListenEQ.run(
                cascade.coefficients, mask: cascade.mask, state: cascade.state, left: left, right: right, frames: count)
            let cut = deEss(track, left, right, count: count, samples: cascade.samples, gains: cascade.gains)
            if let cut { largest.deess = max(largest.deess ?? 0, cut) }
            if let dynamics = track.pointee.dynamics {
                let chunk = compress(track, sides, cascade, dynamics, deessed: cut != nil, from: first, count: count)
                if dynamics.compressor != nil { largest.compression = max(largest.compression ?? 0, chunk.compression) }
                if dynamics.noiseGate != nil { largest.gate = max(largest.gate ?? 0, chunk.gate) }
            } else {
                for frame in 0..<count {
                    let gains = track.pointee.nextGains()
                    let wet = Double(track.pointee.wet.next())
                    let matched = cascade.output(frame, deessed: cut != nil)
                    sides.add(frame: first + frame, gains: gains, wet: wet, matched: matched)
                }
            }
            first += count
        }
        return largest
    }

    /// Adds one chunk of the section output of `cascade` through the detector (decisions 0084 D5
    /// and 0088). The first pass adds the power of each frame of the section output to the box sum of the
    /// ring and keeps the box sum of each grid frame; the gain computer runs on the grid frames
    /// only; the second pass multiplies each frame of the chunk output (`Cascade.output`) by its
    /// straight-line gain, then adds it to the ring as the wet part of the crossfade with the dry
    /// input. The grid is on the frame count from the detector start. Returns the largest e and the
    /// largest e_g of the grid frames of the chunk.
    private static func compress(
        _ track: UnsafeMutablePointer<ListenPushEntry>, _ sides: Sides, _ cascade: Cascade,
        _ parameters: CompressorDetector.Parameters, deessed: Bool, from first: Int, count: Int
    ) -> CompressorDetector.Largest {
        let (scratch, left) = (cascade.detector, cascade.scratch)
        let right = cascade.stereo ? left + ListenEQ.chunkLimit : left
        let grid = CompressorDetector.grid
        let start = track.pointee.detector.phase
        var (sum, slot, phase, frames) = (track.pointee.detector.sum, track.pointee.slot, start, 0)
        for frame in 0..<count {
            let power = CompressorDetector.power(Float(left[frame]), Float(right[frame]))
            sum += power - scratch.powers[slot]
            scratch.powers[slot] = power
            slot = slot + 1 == parameters.box ? 0 : slot + 1
            if phase == 0 {
                scratch.sums[frames] = sum
                frames += 1
            }
            phase = phase + 1 == grid ? 0 : phase + 1
        }
        (track.pointee.detector.sum, track.pointee.detector.phase, track.pointee.slot) = (sum, phase, slot)
        let largest = CompressorDetector.step(
            scratch.sums, stride: 1, frames: frames, all: true, parameters, scratch, &track.pointee.detector)
        var (index, k) = (0, 0)
        phase = start
        while index < count {
            if phase == 0 { k += 1 }
            let span = min(grid - phase, count - index)
            let (before, last) = (scratch.gains[k], scratch.gains[k + 1])
            for t in 0..<span {
                let line = Double(CompressorDetector.line(before, last, offset: phase + t))
                let gains = track.pointee.nextGains()
                let wet = Double(track.pointee.wet.next())
                let output = cascade.output(index + t, deessed: deessed)
                sides.add(
                    frame: first + index + t, gains: gains, wet: wet, matched: (line * output.left, line * output.right)
                )
            }
            index += span
            phase += span
            if phase == grid { phase = 0 }
        }
        return largest
    }

    /// The source of each device channel under 64 in the list of this call.
    private static func findSources(
        of buffers: UnsafePointer<AudioBuffer>, count: Int, into sources: UnsafeMutablePointer<ListenSource>
    ) {
        sources.update(repeating: ListenSource(samples: nil, stride: 0), count: ListenMix.channelLimit)
        var channel = 0
        for index in 0..<count {
            let buffer = buffers[index]
            let width = Int(buffer.mNumberChannels)
            defer { channel += width }
            guard let data = buffer.mData else { continue }
            let samples = UnsafePointer<Float>(data.assumingMemoryBound(to: Float.self))
            for offset in 0..<width where channel + offset < ListenMix.channelLimit {
                sources[channel + offset] = ListenSource(samples: samples + offset, stride: width)
            }
        }
    }
}
