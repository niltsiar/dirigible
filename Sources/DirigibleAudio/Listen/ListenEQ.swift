/// The process side of the sections of the record monitor (decisions 0044 and 0083 D5): the slots
/// of one entry in transposed direct form II, in Double, in place on one chunk of one or two
/// channels. Slots 0 to 24 hold the sections of a `MatchCascade`, and slots 25 to 28 the sections
/// of an `EQSections`. A mask names the slots that run. The state of an entry holds two values for
/// each slot and channel: the left channel from index 0, the right channel from `rightState`.
enum ListenEQ {
    /// The first EQ slot.
    static let eqSlot = MatchCascade.sectionLimit
    /// The slots of an entry: the match sections, then the four slots of `EQSections`.
    static let slotLimit = eqSlot + 4
    static let rightState = 2 * slotLimit
    static let stateCount = 2 * rightState
    /// After each chunk, each state value under this becomes 0. The smallest pole radius under the
    /// setting limit of `MatchCascade` (0.5243) needs 990 frames to take a value from here to the
    /// smallest normal Double, so a chunk of `chunkLimit` frames leaves no subnormal state of a
    /// match section. An EQ section can have a radius under 0.287: after a digital silence starts,
    /// a state value of it is subnormal for 29 frames or fewer (the 15.65 decades of the subnormal
    /// range at 0.54 decades a frame), and then exact 0 (decision 0083 D5). A state value that is
    /// not finite (after a NaN or an infinite input) also becomes 0, so the next chunk plays finite
    /// frames.
    static let flushLimit = 1e-30
    static let chunkLimit = 512

    /// One section on two channels with its state, the left channel in lane x and the right
    /// channel in lane y. Each call is one frame. b1 x + s2 does not wait for y, so the path from
    /// one output to the next is one multiply and two adds.
    private struct Pair {
        let b0: SIMD2<Double>
        let b1: SIMD2<Double>
        let b2: SIMD2<Double>
        let a1: SIMD2<Double>
        let a2: SIMD2<Double>
        var s1: SIMD2<Double>
        var s2: SIMD2<Double>

        init(_ coefficients: UnsafePointer<Double>, _ left: UnsafePointer<Double>, _ right: UnsafePointer<Double>) {
            b0 = SIMD2(repeating: coefficients[0])
            b1 = SIMD2(repeating: coefficients[1])
            b2 = SIMD2(repeating: coefficients[2])
            a1 = SIMD2(repeating: coefficients[3])
            a2 = SIMD2(repeating: coefficients[4])
            s1 = SIMD2(left[0], right[0])
            s2 = SIMD2(left[1], right[1])
        }

        @inline(__always) mutating func run(_ x: SIMD2<Double>) -> SIMD2<Double> {
            let y = b0 * x + s1
            s1 = (b1 * x + s2) - a1 * y
            s2 = b2 * x - a2 * y
            return y
        }

        func store(_ left: UnsafeMutablePointer<Double>, _ right: UnsafeMutablePointer<Double>) {
            left[0] = s1.x
            left[1] = s2.x
            right[0] = s1.y
            right[1] = s2.y
        }
    }

    /// One section with its state. Each call is one frame.
    private struct Section {
        let b0: Double
        let b1: Double
        let b2: Double
        let a1: Double
        let a2: Double
        var s1: Double
        var s2: Double

        init(_ coefficients: UnsafePointer<Double>, _ state: UnsafePointer<Double>) {
            (b0, b1, b2, a1, a2) = (coefficients[0], coefficients[1], coefficients[2], coefficients[3], coefficients[4])
            (s1, s2) = (state[0], state[1])
        }

        @inline(__always) mutating func run(_ x: Double) -> Double {
            let y = b0 * x + s1
            s1 = b1 * x - a1 * y + s2
            s2 = b2 * x - a2 * y
            return y
        }

        func store(_ state: UnsafeMutablePointer<Double>) {
            state[0] = s1
            state[1] = s2
        }
    }

    // MARK: Real-time path: pointer math only.

    /// Runs the slots of `mask` of `coefficients` on `frames` frames of `left`, and of `right`
    /// when it is not nil, in place, then flushes the state. A stereo section runs both channels
    /// in one `SIMD2`. With no `right`, the right state becomes 0, so a later stereo chunk plays no
    /// old audio of the right chain.
    static func run(
        _ coefficients: UnsafePointer<Double>, mask: UInt32, state: UnsafeMutablePointer<Double>,
        left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>?, frames: Int
    ) {
        assert(frames <= chunkLimit && mask >> slotLimit == 0)
        var slots = mask
        while slots != 0 {
            let index = slots.trailingZeroBitCount
            slots &= slots - 1
            let values = coefficients + MatchCascade.coefficientCount * index
            if let right {
                var section = Pair(values, state + 2 * index, state + rightState + 2 * index)
                for frame in 0..<frames {
                    let output = section.run(SIMD2(left[frame], right[frame]))
                    left[frame] = output.x
                    right[frame] = output.y
                }
                section.store(state + 2 * index, state + rightState + 2 * index)
            } else {
                var section = Section(values, state + 2 * index)
                for frame in 0..<frames { left[frame] = section.run(left[frame]) }
                section.store(state + 2 * index)
            }
        }
        if right == nil { (state + rightState).update(repeating: 0, count: rightState) }
        for index in 0..<stateCount where !(state[index].magnitude >= flushLimit && state[index].isFinite) {
            state[index] = 0
        }
    }
}
