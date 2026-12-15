import Accelerate
import Foundation

/// The detector of a track compressor (decision 0084 D2): the gain of each frame from a 10 ms RMS
/// box in Int64 fixed point, the soft knee, a 10 ms hold, and a release that reaches 0 dB in a
/// finite count of frames. The gain computer runs on the grid frames only, and the gain between two
/// grid frames is a straight line. So the gain of a frame is a function of the M + G frames before
/// it and of the grid phase only.
/// A run can go on the IO thread: the state is plain data, the owner gives the scratch, and a run
/// allocates nothing, takes no lock, and calls only vForce, vDSP, and `memmove`.
struct CompressorDetector {
    /// The frames between two grid frames: G.
    static let grid = 8
    /// The most frames of one block of the run. A longer run goes in blocks.
    static let blockLimit = 4_096
    /// The largest reduction in dB.
    static let cap: Float = 20
    /// The power of a sample of 1.0 in the fixed point of the box sum.
    static let fixedOne = 1_099_511_627_776.0

    /// The carried values between two runs.
    struct State: Sendable {
        var sum: Int64 = 0
        /// The offset of the next frame after its grid frame: 0 on a grid frame.
        var phase: Int
        /// The release level e of the last grid frame, in dB.
        var level: Float = 0
        /// The gains of the grid frame before the last one and of the last one.
        var previousGain: Float
        var gain: Float
    }

    /// The memory of a detector: the history of the box and of the hold, and the work of one block.
    /// The owner allocates it off the IO thread, for the largest box of its rates, and deallocates it.
    struct Scratch {
        let boxLimit: Int
        let holdLimit: Int
        /// The powers of the last box frames, then the powers of a block. The record monitor keeps
        /// only the last box frames, as a ring (decision 0084 D5).
        let powers: UnsafeMutablePointer<Int64>
        let sums: UnsafeMutablePointer<Int64>
        /// The reductions of the last hold - 1 grid frames, then the reductions of a block.
        let reductions: UnsafeMutablePointer<Float>
        let held: UnsafeMutablePointer<Float>
        /// The levels and the gains of the grid frames of a block, after the two grid frames of the state.
        let levels: UnsafeMutablePointer<Float>
        let gains: UnsafeMutablePointer<Float>
        let picked: UnsafeMutablePointer<Int32>
        let work: UnsafeMutablePointer<Float>
        let result: UnsafeMutablePointer<Float>

        static let gridLimit = blockLimit / grid + 2

        /// The scratch of the parameters of `sampleRate` and of each lower rate.
        static func allocate(sampleRate: Int) -> Scratch {
            let box = sampleRate / 100
            let hold = (box - 1) / grid + 1
            func zeros<T: Numeric>(_ count: Int, _: T.Type) -> UnsafeMutablePointer<T> {
                let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
                pointer.initialize(repeating: 0, count: count)
                return pointer
            }
            return Scratch(
                boxLimit: box, holdLimit: hold, powers: zeros(box + blockLimit, Int64.self),
                sums: zeros(blockLimit, Int64.self), reductions: zeros(hold - 1 + gridLimit, Float.self),
                held: zeros(gridLimit, Float.self), levels: zeros(gridLimit, Float.self),
                gains: zeros(gridLimit, Float.self), picked: zeros(gridLimit, Int32.self),
                work: zeros(gridLimit, Float.self), result: zeros(gridLimit, Float.self))
        }

        func deallocate() {
            powers.deallocate()
            sums.deallocate()
            reductions.deallocate()
            held.deallocate()
            levels.deallocate()
            gains.deallocate()
            picked.deallocate()
            work.deallocate()
            result.deallocate()
        }
    }

    let parameters: Parameters
    private let scratch: Scratch
    private(set) var state: State

    init(parameters: Parameters, scratch: Scratch, phase: Int = 0) {
        precondition(
            parameters.box <= scratch.boxLimit && parameters.holdCount <= scratch.holdLimit,
            "The scratch holds the box and the hold of the parameters")
        self.parameters = parameters
        self.scratch = scratch
        state = State(phase: 0, previousGain: parameters.unity, gain: parameters.unity)
        reset(phase: phase)
    }

    /// The zero state: no power in the box, no reduction in the hold, and e = 0. `phase` is the
    /// offset of the next frame after its grid frame.
    mutating func reset(phase: Int) {
        precondition((0..<Self.grid).contains(phase), "A grid phase is from 0 to G - 1")
        state = Self.start(parameters, scratch, phase: phase)
    }

    /// Sets the box and the hold history of `s` to zero, and gives the zero state.
    static func start(_ p: Parameters, _ s: Scratch, phase: Int = 0) -> State {
        s.powers.update(repeating: 0, count: p.box)
        s.reductions.update(repeating: 0, count: p.holdCount - 1)
        return State(phase: phase, previousGain: p.unity, gain: p.unity)
    }

    /// Runs the next `count` frames of a linked stereo pair. With `gains`, writes the gain of each
    /// frame; with none (the frames before a piece), only carries the state. Returns the largest e
    /// in dB of the grid frames of the run (decision 0084 D8).
    @discardableResult
    mutating func run(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int, gains: UnsafeMutablePointer<Float>?
    ) -> Float {
        var (done, largest): (Int, Float) = (0, 0)
        while done < count {
            let frames = min(Self.blockLimit, count - done)
            largest = max(largest, block(left + done, right + done, count: frames, gains: gains.map { $0 + done }))
            done += frames
        }
        return largest
    }

    private mutating func block(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int, gains: UnsafeMutablePointer<Float>?
    ) -> Float {
        let (p, s, grid) = (parameters, scratch, Self.grid)
        let fresh = s.powers + p.box
        for index in 0..<count { fresh[index] = Self.power(left[index], right[index]) }
        var sum = state.sum
        for index in 0..<count {
            sum += fresh[index] - s.powers[index]
            s.sums[index] = sum
        }
        state.sum = sum
        memmove(s.powers, s.powers + count, p.box * MemoryLayout<Int64>.stride)

        // The grid frames of the block.
        let start = state.phase
        let first = (grid - start) % grid
        let frames = first < count ? (count - 1 - first) / grid + 1 : 0
        let largest = Self.step(s.sums + first, stride: grid, frames: frames, all: gains != nil, p, s, &state)
        state.phase = (start + count) % grid
        guard let gains else { return largest }

        // The straight line from the gain of the grid frame before to the gain of the last one.
        var (index, k, phase) = (0, 0, start)
        while index < count {
            if phase == 0 { k += 1 }
            let span = min(grid - phase, count - index)
            let (before, last) = (s.gains[k], s.gains[k + 1])
            for t in 0..<span { gains[index + t] = Self.line(before, last, offset: phase + t) }
            index += span
            phase += span
            if phase == grid { phase = 0 }
        }
        return largest
    }

    /// The gain computer on `frames` grid frames whose box sums are `sums[0]`, `sums[stride]`, and
    /// on: the reduction, the hold, and the release of each, into `state.level`, and the gain of
    /// each into `s.gains` from index 2, after the two gains of `state`. With `all` false, only the
    /// last two gains, for the next block. Returns the largest e of the `frames` grid frames, 0 for none.
    static func step(
        _ sums: UnsafePointer<Int64>, stride: Int, frames: Int, all: Bool, _ p: Parameters, _ s: Scratch,
        _ state: inout State
    ) -> Float {
        let keep = p.holdCount - 1
        let current = s.reductions + keep
        var logged = 0
        for k in 0..<frames {
            current[k] = 0
            let boxSum = sums[k * stride]
            guard boxSum >= p.kneeSum else { continue }
            s.picked[logged] = Int32(k)
            s.work[logged] = Float(Double(boxSum) * p.sumScale)
            logged += 1
        }
        if logged > 0 {
            var length = Int32(logged)
            vvlog10f(s.result, s.work, &length)
            for m in 0..<logged { current[Int(s.picked[m])] = reduction(10 * s.result[m] - p.threshold, p) }
        }
        if frames > 0 {
            vDSP_vswmax(s.reductions, 1, s.held, 1, vDSP_Length(frames), vDSP_Length(p.holdCount))
            memmove(s.reductions, s.reductions + frames, keep * MemoryLayout<Float>.stride)
        }
        var (level, largest) = (state.level, Float(0))
        for k in 0..<frames {
            let released = level * p.release - p.step
            let held = s.held[k]
            level = held >= released ? held : released
            s.levels[k] = level
            largest = max(largest, level)
        }
        state.level = level
        s.gains[0] = state.previousGain
        s.gains[1] = state.gain
        gridGains(from: all ? 0 : max(0, frames - 2), to: frames, p, s)
        (state.previousGain, state.gain) = (s.gains[frames], s.gains[frames + 1])
        return largest
    }

    /// The gain at `offset` frames after a grid frame: the straight line from `before`, the gain of
    /// the grid frame before, to `last`, the gain of the last grid frame.
    @inline(__always) static func line(_ before: Float, _ last: Float, offset: Int) -> Float {
        let j = Float(offset)
        return before * ((Float(grid) - 1 - j) / Float(grid)) + last * ((j + 1) / Float(grid))
    }

    /// The gains of the grid frames `lower..<upper` of the block into `s.gains` from index 2: the
    /// makeup gain at e = 0, else `vvexpf` of (makeup - e) ln(10) / 20.
    private static func gridGains(from lower: Int, to upper: Int, _ p: Parameters, _ s: Scratch) {
        var count = 0
        for k in lower..<upper {
            if s.levels[k] == 0 {
                s.gains[k + 2] = p.unity
            } else {
                s.picked[count] = Int32(k)
                s.work[count] = (p.makeup - s.levels[k]) * p.exponentScale
                count += 1
            }
        }
        guard count > 0 else { return }
        var length = Int32(count)
        vvexpf(s.result, s.work, &length)
        for m in 0..<count { s.gains[Int(s.picked[m]) + 2] = s.result[m] }
    }

    /// The power of a linked stereo frame in fixed point: a non-finite sample counts as 0, and a
    /// sample over 8.0 as 8.0, so the conversion to Int64 never traps.
    @inline(__always) static func power(_ left: Float, _ right: Float) -> Int64 {
        let l = Double(left.isFinite ? min(abs(left), 8) : 0)
        let r = Double(right.isFinite ? min(abs(right), 8) : 0)
        return Int64((l * l + r * r) * 0.5 * fixedOne)
    }

    /// The reduction in dB of the soft knee at `over` dB over the threshold, at most the cap.
    @inline(__always) private static func reduction(_ over: Float, _ p: Parameters) -> Float {
        var reduction: Float = 0
        if 2 * over > p.knee {
            reduction = p.slope * over
        } else if 2 * over >= -p.knee {
            let k = over + p.knee / 2
            reduction = p.slope * k * k / (2 * p.knee)
        }
        return reduction > cap ? cap : reduction
    }
}
