import Atomics

/// The level of the noise gate of one entry over the last 0.1 to 0.2 s: the largest level of the
/// block that fills and of the block before it. One push can be 128 frames, much shorter than the
/// time between two reads of the meter.
struct ListenHeldLevel {
    private var current: Float = 0
    private var before: Float = 0
    private var frames = 0

    /// Adds `level`, the largest level of a push of `count` frames, and gives the held level. A block
    /// has `block` frames or more.
    @inline(__always) mutating func add(_ level: Float, frames count: Int, block: Int) -> Float {
        if frames >= block { (before, current, frames) = (current, 0, 0) }
        current = max(current, level)
        frames += count
        return max(before, current)
    }
}

// MARK: Real-time path: compares and atomic stores only.

extension ListenRing {
    /// True when both are nil, or both have the same parts with the same box and hold lengths.
    static func sameParts(_ one: CompressorDetector.Parameters?, _ other: CompressorDetector.Parameters?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return (one.compressor == nil) == (other.compressor == nil)
            && one.noiseGate?.holdCount == other.noiseGate?.holdCount && one.box == other.box
            && one.holdCount == other.holdCount
    }

    /// The largest compressor reduction, de-ess cut, and noise gate cut of one push, in dB, and the
    /// largest level that the noise gate compared, as a power: nil for a part that the push did not
    /// play, and for a track at a gain of 0 on both sides.
    typealias Largest = (compression: Float?, deess: Float?, gate: Float?, level: Float?)

    /// Stores the meter word of `value`: `generation` over the bits of the value, or 0 for none.
    @inline(__always) static func store(
        _ value: Float?, _ generation: UInt32, at word: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    ) {
        let bits = value.map { UInt64(generation) << 32 | UInt64($0.bitPattern) } ?? 0
        UnsafeAtomic<UInt64>(at: word).store(bits, ordering: .relaxed)
    }
}
