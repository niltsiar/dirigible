import Accelerate
import Foundation

/// The split and the detector of a track de-ess (decision 0086), in the shape of the compressor
/// detector (decision 0084 D2). The Linkwitz-Riley split of decision 0064 D5 runs in Double, in
/// transposed direct form II. The levels are the box powers of the full band and of the first
/// high-pass over the same 10 ms box, in Int64 fixed point. On the grid frames: the ratio in dB, the
/// static cut clamp((ratio + 10) x D / 10, 0, D), no cut under -100 dBFS, and a release that reaches
/// 0 dB in a finite count of frames. The gain between two grid frames is a straight line, and the
/// output is low + g x high, one g for both channels. So the gain of a frame is a function of the
/// M_d frames before it and of the grid phase only.
/// A run can go on the IO thread: the state is plain data in the scratch of the owner, and a run
/// allocates nothing, takes no lock, and calls only vForce and `memmove`.
struct DeEssDetector {
    /// The frames between two grid frames: G.
    static let grid = CompressorDetector.grid
    /// The most frames of one block of the run. A longer run goes in blocks.
    static let blockLimit = CompressorDetector.blockLimit
    /// The largest cut in dB.
    static let cap: Float = 40

    /// The carried values between two runs, apart from the split state and the box history of the scratch.
    struct State: Sendable {
        var fullSum: Int64 = 0
        var highSum: Int64 = 0
        /// The offset of the next frame after its grid frame: 0 on a grid frame.
        var phase: Int
        /// The release level e of the last grid frame, in dB.
        var level: Float = 0
        /// The gains of the grid frame before the last one and of the last one.
        var previousGain: Float = 1
        var gain: Float = 1
    }

    /// The memory of a detector: the split state, the box history, and the work of one block. The
    /// owner allocates it off the IO thread, for the largest box of its rates, and deallocates it.
    struct Scratch {
        let boxLimit: Int
        /// The most frames of one block that the power rings hold after the box: at most `blockLimit`.
        /// A run goes in blocks of at most this size.
        let frameLimit: Int
        /// s1 and s2 of the two high-passes and of the two low-passes, for the left channel from
        /// index 0 and for the right channel from index 8.
        let split: UnsafeMutablePointer<Double>
        /// The powers of the last box frames, then the powers of a block.
        let fullPowers: UnsafeMutablePointer<Int64>
        let highPowers: UnsafeMutablePointer<Int64>
        let fullSums: UnsafeMutablePointer<Int64>
        let highSums: UnsafeMutablePointer<Int64>
        /// The low and the high band of a block: the left channel, then the right channel from `blockLimit`.
        let lows: UnsafeMutablePointer<Float>
        let highs: UnsafeMutablePointer<Float>
        /// The first high-pass of a block, in the same layout.
        let firsts: UnsafeMutablePointer<Float>
        /// The cuts, then the levels, of the grid frames of a block; the gains after the two grid
        /// frames of the state.
        let levels: UnsafeMutablePointer<Float>
        let gains: UnsafeMutablePointer<Float>
        let picked: UnsafeMutablePointer<Int32>
        let work: UnsafeMutablePointer<Float>
        let result: UnsafeMutablePointer<Float>

        static let gridLimit = blockLimit / grid + 2

        /// The scratch of the parameters of `sampleRate` and of each lower rate.
        static func allocate(sampleRate: Int) -> Scratch {
            let box = sampleRate / 100
            typealias Memory = CompressorDetector.Scratch
            return Scratch(
                boxLimit: box, frameLimit: blockLimit, split: Memory.zeros(16, Double.self),
                fullPowers: Memory.zeros(box + blockLimit, Int64.self),
                highPowers: Memory.zeros(box + blockLimit, Int64.self), fullSums: Memory.zeros(blockLimit, Int64.self),
                highSums: Memory.zeros(blockLimit, Int64.self), lows: Memory.zeros(2 * blockLimit, Float.self),
                highs: Memory.zeros(2 * blockLimit, Float.self), firsts: Memory.zeros(2 * blockLimit, Float.self),
                levels: Memory.zeros(gridLimit, Float.self),
                gains: Memory.zeros(gridLimit, Float.self), picked: Memory.zeros(gridLimit, Int32.self),
                work: Memory.zeros(gridLimit, Float.self), result: Memory.zeros(gridLimit, Float.self))
        }

        func deallocate() {
            split.deallocate()
            fullPowers.deallocate()
            highPowers.deallocate()
            fullSums.deallocate()
            highSums.deallocate()
            lows.deallocate()
            highs.deallocate()
            firsts.deallocate()
            levels.deallocate()
            gains.deallocate()
            picked.deallocate()
            work.deallocate()
            result.deallocate()
        }
    }

    private(set) var parameters: Parameters
    private let scratch: Scratch
    private(set) var state: State

    init(parameters: Parameters, scratch: Scratch, phase: Int = 0) {
        precondition(parameters.box <= scratch.boxLimit, "The scratch holds the box of the parameters")
        precondition((1...Self.blockLimit).contains(scratch.frameLimit), "The scratch holds a block")
        self.parameters = parameters
        self.scratch = scratch
        state = State(phase: 0)
        reset(phase: phase)
    }

    /// The zero state: no split state, no power in the boxes, and e = 0. `phase` is the offset of the
    /// next frame after its grid frame.
    mutating func reset(phase: Int) {
        precondition((0..<Self.grid).contains(phase), "A grid phase is from 0 to G - 1")
        scratch.split.update(repeating: 0, count: 16)
        scratch.fullPowers.update(repeating: 0, count: parameters.box)
        scratch.highPowers.update(repeating: 0, count: parameters.box)
        state = State(phase: phase)
    }

    /// Plays `parameters` from the next run with the split, the boxes, and the release kept: a new
    /// cut on the same split and box.
    mutating func changeCut(to parameters: Parameters) {
        precondition(parameters.box == self.parameters.box, "A kept state needs the same box")
        self.parameters = parameters
    }

    /// Runs the next `count` frames of a linked stereo pair. With `gains`, writes the gain of each
    /// frame and the output in place of the input; with none (the frames before a piece), only
    /// carries the state. Then each split state value that is not finite or is under
    /// `ListenEQ.flushLimit` becomes 0. A run of more than `scratch.frameLimit` frames goes in blocks of
    /// that size, so it never writes past a power ring. Returns the largest e in dB of the grid frames of the run.
    @discardableResult
    mutating func run(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int,
        gains: UnsafeMutablePointer<Float>?
    ) -> Float {
        var (done, largest): (Int, Float) = (0, 0)
        while done < count {
            let frames = min(scratch.frameLimit, count - done)
            largest = max(largest, block(left + done, right + done, count: frames, gains: gains.map { $0 + done }))
            done += frames
        }
        for index in 0..<16
        where !(scratch.split[index].magnitude >= ListenEQ.flushLimit && scratch.split[index].isFinite) {
            scratch.split[index] = 0
        }
        return largest
    }

    private mutating func block(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int,
        gains: UnsafeMutablePointer<Float>?
    ) -> Float {
        let (p, s, grid) = (parameters, scratch, Self.grid)
        split(left, right, count: count, bands: gains != nil)

        // The grid frames of the block, and the box sums of each. A sum stays under 2^57, so the
        // wrapping adds give the exact sum.
        let start = state.phase
        let first = (grid - start) % grid
        let frames = first < count ? (count - 1 - first) / grid + 1 : 0
        var (full, high, from) = (state.fullSum, state.highSum, 0)
        for k in 0..<frames {
            for index in from...(first + k * grid) {
                full &+= s.fullPowers[p.box + index] &- s.fullPowers[index]
                high &+= s.highPowers[p.box + index] &- s.highPowers[index]
            }
            (s.fullSums[k], s.highSums[k]) = (full, high)
            from = first + k * grid + 1
        }
        for index in from..<count {
            full &+= s.fullPowers[p.box + index] &- s.fullPowers[index]
            high &+= s.highPowers[p.box + index] &- s.highPowers[index]
        }
        (state.fullSum, state.highSum) = (full, high)
        memmove(s.fullPowers, s.fullPowers + count, p.box * MemoryLayout<Int64>.stride)
        memmove(s.highPowers, s.highPowers + count, p.box * MemoryLayout<Int64>.stride)
        let largest = step(frames: frames, all: gains != nil)
        state.phase = (start + count) % grid
        guard let gains else { return largest }

        // The straight line from the gain of the grid frame before to the gain of the last one. A
        // whole grid span takes the weights of `CompressorDetector.line` in one SIMD8, with its bits.
        let offsets = SIMD8<Float>(0, 1, 2, 3, 4, 5, 6, 7)
        let (beforeWeights, lastWeights) = ((Float(grid) - 1 - offsets) / Float(grid), (offsets + 1) / Float(grid))
        var (index, k, phase) = (0, 0, start)
        while index < count {
            if phase == 0 { k += 1 }
            let span = min(grid - phase, count - index)
            let (before, last) = (s.gains[k], s.gains[k + 1])
            if span == grid, grid == offsets.scalarCount {
                let line = before * beforeWeights + last * lastWeights
                UnsafeMutableRawPointer(gains + index).storeBytes(of: line, as: SIMD8<Float>.self)
            } else {
                for t in 0..<span { gains[index + t] = CompressorDetector.line(before, last, offset: phase + t) }
            }
            index += span
            phase += span
            if phase == grid { phase = 0 }
        }
        let (rightLows, rightHighs) = (s.lows + Self.blockLimit, s.highs + Self.blockLimit)
        for index in 0..<count {
            let gain = gains[index]
            left[index] = s.lows[index] + gain * s.highs[index]
            right[index] = rightLows[index] + gain * rightHighs[index]
        }
        return largest
    }

    /// The split of `count` frames: the box powers of the full band and of the first high-pass, and
    /// with `bands`, the low and the high band of each channel. The left channel is lane x and the
    /// right channel lane y of each section state.
    private func split(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int, bands: Bool) {
        let (p, s) = (parameters, scratch)
        let (hp, lp, state) = (p.high, p.low, s.split)
        let (rightLows, rightHighs) = (s.lows + Self.blockLimit, s.highs + Self.blockLimit)
        let (firstLefts, firstRights) = (s.firsts, s.firsts + Self.blockLimit)
        var v = (
            SIMD2(state[0], state[8]), SIMD2(state[1], state[9]), SIMD2(state[2], state[10]),
            SIMD2(state[3], state[11]), SIMD2(state[4], state[12]), SIMD2(state[5], state[13]),
            SIMD2(state[6], state[14]), SIMD2(state[7], state[15])
        )
        for index in 0..<count {
            let x = SIMD2(Double(left[index]), Double(right[index]))
            let first = Self.run(hp, &v.0, &v.1, x)
            let high = Self.run(hp, &v.2, &v.3, first)
            let low = Self.run(lp, &v.6, &v.7, Self.run(lp, &v.4, &v.5, x))
            firstLefts[index] = Float(first.x)
            firstRights[index] = Float(first.y)
            guard bands else { continue }
            s.lows[index] = Float(low.x)
            s.highs[index] = Float(high.x)
            rightLows[index] = Float(low.y)
            rightHighs[index] = Float(high.y)
        }
        (state[0], state[8], state[1], state[9]) = (v.0.x, v.0.y, v.1.x, v.1.y)
        (state[2], state[10], state[3], state[11]) = (v.2.x, v.2.y, v.3.x, v.3.y)
        (state[4], state[12], state[5], state[13]) = (v.4.x, v.4.y, v.5.x, v.5.y)
        (state[6], state[14], state[7], state[15]) = (v.6.x, v.6.y, v.7.x, v.7.y)
        Self.powers(left, right, into: s.fullPowers + p.box, count: count)
        Self.powers(firstLefts, firstRights, into: s.highPowers + p.box, count: count)
    }

    /// One frame of one section on both channels with the state `s1` and `s2`.
    @inline(__always) private static func run(
        _ c: Section, _ s1: inout SIMD2<Double>, _ s2: inout SIMD2<Double>, _ x: SIMD2<Double>
    ) -> SIMD2<Double> {
        let y = c.b0 * x + s1
        s1 = c.b1 * x - c.a1 * y + s2
        s2 = c.b2 * x - c.a2 * y
        return y
    }

    /// `CompressorDetector.power` of each frame, four frames at a time: the clamp on the bits (a
    /// non-finite sample has the bits 0x7f800000 or more), the same Double value, and its truncation.
    /// The value is under 2^52, so the bits of value + 2^52 less those of 2^52 are the value to the
    /// nearest integer, 1 too large where that rounded up.
    static func powers(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, into powers: UnsafeMutablePointer<Int64>,
        count: Int
    ) {
        let magic = SIMD2<Double>(repeating: 0x1p52)
        let magicBits = unsafeBitCast(magic, to: SIMD2<Int64>.self)
        @inline(__always) func clamped(_ samples: UnsafePointer<Float>) -> SIMD4<Float> {
            let bits = UnsafeRawPointer(samples).loadUnaligned(as: SIMD4<Int32>.self) & 0x7fff_ffff
            let limit = SIMD4<Int32>(repeating: Int32(bitPattern: Float(8).bitPattern))
            return unsafeBitCast(
                pointwiseMin(bits, limit).replacing(with: 0, where: bits .>= 0x7f80_0000), to: SIMD4<Float>.self)
        }
        @inline(__always) func truncated(_ value: SIMD2<Double>) -> SIMD2<Int64> {
            let rounded = value + magic
            let bits = unsafeBitCast(rounded, to: SIMD2<Int64>.self) &- magicBits
            return bits.replacing(with: bits &- 1, where: rounded - magic .> value)
        }
        var index = 0
        while index + 4 <= count {
            let (l, r) = (clamped(left + index), clamped(right + index))
            let (l0, l1) = (SIMD2<Double>(l.lowHalf), SIMD2<Double>(l.highHalf))
            let (r0, r1) = (SIMD2<Double>(r.lowHalf), SIMD2<Double>(r.highHalf))
            let first = truncated((l0 * l0 + r0 * r0) * 0.5 * CompressorDetector.fixedOne)
            let second = truncated((l1 * l1 + r1 * r1) * 0.5 * CompressorDetector.fixedOne)
            UnsafeMutableRawPointer(powers + index).storeBytes(of: first, as: SIMD2<Int64>.self)
            UnsafeMutableRawPointer(powers + index + 2).storeBytes(of: second, as: SIMD2<Int64>.self)
            index += 4
        }
        for frame in index..<count { powers[frame] = CompressorDetector.power(left[frame], right[frame]) }
    }

    /// The cut and the release of the `frames` grid frames of the block, whose box sums are in
    /// `s.fullSums` and `s.highSums`, into `state.level`, and the gain of each into `s.gains` from
    /// index 2, after the two gains of `state`. With `all` false, only the last two gains, for the
    /// next block. Returns the largest e of the grid frames, 0 for none.
    private mutating func step(frames: Int, all: Bool) -> Float {
        let (p, s) = (parameters, scratch)
        var logged = 0
        for k in 0..<frames {
            s.levels[k] = 0
            let (full, high) = (s.fullSums[k], s.highSums[k])
            // Under -100 dBFS, or a ratio at or under -10 dB: no cut. Not `10 * high`: it overflows.
            guard full >= p.gateSum && high > full / 10 else { continue }
            s.picked[logged] = Int32(k)
            s.work[logged] = Float(Double(high) / Double(full))
            logged += 1
        }
        if logged > 0 {
            var length = Int32(logged)
            vvlog10f(s.result, s.work, &length)
            for m in 0..<logged {
                s.levels[Int(s.picked[m])] = min(max((10 * s.result[m] + 10) * p.slope, 0), p.decibels)
            }
        }
        var (level, largest) = (state.level, Float(0))
        for k in 0..<frames {
            let released = level * p.release - p.step
            let cut = s.levels[k]
            level = cut >= released ? cut : released
            s.levels[k] = level
            largest = max(largest, level)
        }
        state.level = level
        s.gains[0] = state.previousGain
        s.gains[1] = state.gain
        var count = 0
        for k in (all ? 0 : max(0, frames - 2))..<frames {
            if s.levels[k] == 0 {
                s.gains[k + 2] = 1
            } else {
                s.picked[count] = Int32(k)
                s.work[count] = -s.levels[k] * p.exponentScale
                count += 1
            }
        }
        if count > 0 {
            var length = Int32(count)
            vvexpf(s.result, s.work, &length)
            for m in 0..<count { s.gains[Int(s.picked[m]) + 2] = s.result[m] }
        }
        (state.previousGain, state.gain) = (s.gains[frames], s.gains[frames + 1])
        return largest
    }
}
