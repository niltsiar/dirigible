/// A seeded speech-like signal, as probe P1 of F74: noise bursts of 0.1 to 0.6 s at 0.05 to 0.3
/// of full scale, with gaps of 0.05 to 0.8 s at 0.002. A frame is a function of the seed and its
/// index, so a test reads any range without the whole signal in memory.
public struct SpeechLike: Sendable {
    public let seed: UInt64
    public let length: Int
    private let starts: [Int]
    private let levels: [Float]

    public init(seconds: Double, rate: Int, seed: UInt64) {
        var random = SeededGenerator(seed: seed)
        var (starts, levels, frame) = ([Int](), [Float](), 0)
        let length = Int(seconds * Double(rate))
        while frame < length {
            starts.append(frame)
            levels.append(Float.random(in: 0.05...0.3, using: &random))
            frame += Int(Double.random(in: 0.1...0.6, using: &random) * Double(rate))
            starts.append(frame)
            levels.append(0.002)
            frame += Int(Double.random(in: 0.05...0.8, using: &random) * Double(rate))
        }
        (self.seed, self.length, self.starts, self.levels) = (seed, length, starts, levels)
    }

    /// The frames of `range`; a frame outside the signal is 0.
    public func frames(_ range: Range<Int>) -> [Float] {
        var out = [Float](repeating: 0, count: range.count)
        var part = max(0, (starts.lastIndex { $0 <= max(range.lowerBound, 0) } ?? 0))
        for frame in range where frame >= 0 && frame < length {
            while part + 1 < starts.count && starts[part + 1] <= frame { part += 1 }
            out[frame - range.lowerBound] = levels[part] * Self.noise(seed, frame)
        }
        return out
    }

    /// A uniform value in -1..<1 from the seed and the frame (SplitMix64 of both).
    public static func noise(_ seed: UInt64, _ frame: Int) -> Float {
        var value = seed &* 0xD1B5_4A32_D192_ED03 &+ UInt64(frame) &* 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return Float(Int64(bitPattern: value ^ (value >> 31)) >> 40) / Float(1 << 23)
    }

    /// Writes the signal over `out`, the frames of `range`: from frame `lag` on, stretched by `ratio`, with
    /// linear interpolation.
    public func write(over out: inout [Float], of range: Range<Int>, lag: Int, ratio: Double) {
        let low = max(range.lowerBound, lag)
        let high = min(range.upperBound, lag + Int(Double(length - 1) * ratio))
        guard low < high else { return }
        let first = Int(Double(low - lag) / ratio)
        let source = frames(first..<Int(Double(high - lag) / ratio) + 2)
        for frame in low..<high {
            let time = Double(frame - lag) / ratio - Double(first)
            let index = Int(time)
            let weight = Float(time - Double(index))
            out[frame - range.lowerBound] = source[index] * (1 - weight) + source[index + 1] * weight
        }
    }
}
