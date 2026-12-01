/// The process side of the voice match of the record monitor (decision 0044): the sections of a
/// `MatchCascade` in transposed direct form II, in Double, in place on one chunk of one or two
/// channels. The state of an entry holds two values for each section and channel: the left
/// channel from index 0, the right channel from `rightState`.
enum ListenEQ {
    static let rightState = 2 * MatchCascade.sectionLimit
    static let stateCount = 2 * rightState
    /// After each chunk, each state value under this becomes 0. The smallest pole radius under the
    /// setting limit of `MatchCascade` (0.5243) needs 990 frames to take a value from here to the
    /// smallest normal Double, so a chunk of `chunkLimit` frames leaves no subnormal state. A state
    /// value that is not finite (after a NaN or an infinite input) also becomes 0, so the next
    /// chunk plays finite frames.
    static let flushLimit = 1e-30
    static let chunkLimit = 512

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

    /// Runs `sections` sections of `coefficients` on `frames` frames of `left`, and of `right`
    /// when it is not nil, in place, then flushes the state. The two channels run as independent
    /// chains in one loop. With no `right`, the right state becomes 0, so a later stereo chunk
    /// plays no old audio of the right chain.
    static func run(
        _ coefficients: UnsafePointer<Double>, sections: Int, state: UnsafeMutablePointer<Double>,
        left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>?, frames: Int
    ) {
        assert(frames <= chunkLimit && sections <= MatchCascade.sectionLimit)
        for index in 0..<sections {
            let section = coefficients + MatchCascade.coefficientCount * index
            var leftSection = Section(section, state + 2 * index)
            if let right {
                var rightSection = Section(section, state + rightState + 2 * index)
                for frame in 0..<frames {
                    left[frame] = leftSection.run(left[frame])
                    right[frame] = rightSection.run(right[frame])
                }
                rightSection.store(state + rightState + 2 * index)
            } else {
                for frame in 0..<frames { left[frame] = leftSection.run(left[frame]) }
            }
            leftSection.store(state + 2 * index)
        }
        if right == nil { (state + rightState).update(repeating: 0, count: rightState) }
        for index in 0..<stateCount where !(state[index].magnitude >= flushLimit && state[index].isFinite) {
            state[index] = 0
        }
    }
}
