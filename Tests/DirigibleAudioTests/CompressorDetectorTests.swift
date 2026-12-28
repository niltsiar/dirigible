import Accelerate
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The compressor detector (decision 0084 D2, criterion C2): the gain of a frame is a function of
/// the M + G frames before it and of the grid phase only, bit for bit, for each block size and each
/// push pattern; M + G fits the free history of a match block; a non-finite sample counts as 0.
struct CompressorDetectorTests {
    private static let rates = [44_100, 48_000, 96_000]

    private static func parameters(_ amount: Int, rate: Int) throws -> CompressorDetector.Parameters {
        try #require(
            CompressorDetector.Parameters(
                curve: try TrackCompressor.Amount(amount).curve, noiseGate: nil, sampleRate: rate))
    }

    /// C2 a: noise bursts from -40 to -3 dBFS RMS with gaps of 20 to 300 ms over 3 s, and a
    /// full-scale burst of 200 ms from 1.5 s, which ends at `burstEnd`.
    private static func bursts(rate: Int) -> (signal: Stereo, burstEnd: Int) {
        var random = SeededGenerator(seed: UInt64(rate))
        let count = 3 * rate
        var signal = Stereo(left: [Float](repeating: 0, count: count), right: [Float](repeating: 0, count: count))
        var frame = 0
        while frame < count {
            frame += Int.random(in: (rate / 50)...(rate * 3 / 10), using: &random)
            let length = Int.random(in: (rate / 50)...(rate * 3 / 10), using: &random)
            // Uniform noise of peak p has an RMS of p / sqrt(3).
            let peak = pow(10, Float.random(in: -40 ... -3, using: &random) / 20) * Float(3).squareRoot()
            for index in min(frame, count)..<min(frame + length, count) {
                signal.left[index] = Float.random(in: -peak...peak, using: &random)
                signal.right[index] = Float.random(in: -peak...peak, using: &random)
            }
            frame += length
        }
        let burst = (3 * rate / 2)..<(3 * rate / 2 + rate / 5)
        for index in burst {
            signal.left[index] = Float.random(in: -1...1, using: &random)
            signal.right[index] = Float.random(in: -1...1, using: &random)
        }
        return (signal, burst.upperBound)
    }

    /// The frames whose gains differ in bits.
    static func mismatches(_ played: [Float], _ expected: [Float]) -> Int {
        guard played.count == expected.count else { return max(played.count, expected.count) }
        let same = played.withUnsafeBytes { a in
            expected.withUnsafeBytes { b in memcmp(a.baseAddress, b.baseAddress, a.count) == 0 }
        }
        return same ? 0 : zip(played, expected).count { $0.bitPattern != $1.bitPattern }
    }
}

extension CompressorDetectorTests {
    struct Stereo {
        var left: [Float]
        var right: [Float]
        var count: Int { left.count }
    }

    /// A detector with its own scratch, over arrays.
    final class Runner {
        var detector: CompressorDetector
        private let scratch: CompressorDetector.Scratch

        init(_ parameters: CompressorDetector.Parameters, rate: Int, phase: Int = 0) {
            scratch = .allocate(sampleRate: rate)
            detector = CompressorDetector(parameters: parameters, scratch: scratch, phase: phase)
        }

        deinit { scratch.deallocate() }

        /// The largest values of the last `run`.
        private(set) var largest: CompressorDetector.Largest = (0, 0, 0)

        /// Runs the frames of `range` in pieces of the sizes of `pieces`, in turn. With `keep`, gives
        /// the gain of each frame; else gives no gain (the frames before a piece).
        func run(_ signal: Stereo, _ range: Range<Int>, pieces: [Int] = [.max], keep: Bool = true) -> [Float] {
            var gains = [Float](repeating: .nan, count: keep ? range.count : 0)
            largest = (0, 0, 0)
            signal.left.withUnsafeBufferPointer { left in
                signal.right.withUnsafeBufferPointer { right in
                    gains.withUnsafeMutableBufferPointer { out in
                        var (done, index) = (0, 0)
                        while done < range.count {
                            let count = min(pieces[index % pieces.count], range.count - done)
                            let first = range.lowerBound + done
                            let piece = detector.run(
                                left.baseAddress! + first, right.baseAddress! + first, count: count,
                                gains: keep ? out.baseAddress! + done : nil)
                            largest = (
                                max(largest.compression, piece.compression), max(largest.gate, piece.gate),
                                max(largest.level, piece.level)
                            )
                            (done, index) = (done + count, index + 1)
                        }
                    }
                }
            }
            return gains
        }

        /// The gains of `range` after a reset at the first grid frame from `first`.
        func coldStart(_ signal: Stereo, _ range: Range<Int>, from first: Int) -> [Float] {
            detector.reset(phase: 0)
            let grid = CompressorDetector.grid
            let start = min((first + grid - 1) / grid * grid, range.lowerBound)
            _ = run(signal, start..<range.lowerBound, keep: false)
            return run(signal, range)
        }
    }

    /// The scalar grid form of records 0084 D2 and 0088 D2, one frame at a time, with vForce calls
    /// of count 1: the oracle of the block form.
    struct ScalarGrid {
        let parameters: CompressorDetector.Parameters
        var powers: [Int64]
        var reductions: [Float]
        var openings: [Float]
        var (sum, slot, held, gateSlot, phase): (Int64, Int, Int, Int, Int)
        var (level, opening): (Float, Float) = (0, 0)
        var (previousGain, gain): (Float, Float)

        init(_ parameters: CompressorDetector.Parameters, phase: Int) {
            self.parameters = parameters
            powers = [Int64](repeating: 0, count: parameters.box)
            reductions = [Float](repeating: 0, count: parameters.holdCount)
            openings = [Float](repeating: 0, count: parameters.noiseGate?.holdCount ?? 1)
            (sum, slot, held, gateSlot, self.phase) = (0, 0, 0, 0, phase)
            (previousGain, gain) = (parameters.unity, parameters.unity)
        }

        mutating func next(_ left: Float, _ right: Float) -> Float {
            let p = parameters
            func clamped(_ sample: Float) -> Double { Double(sample.isFinite ? min(abs(sample), 8) : 0) }
            func log10(_ sum: Int64) -> Float {
                var (mean, logged, one) = (Float(Double(sum) * p.sumScale), Float(0), Int32(1))
                vvlog10f(&logged, &mean, &one)
                return logged
            }
            let (l, r) = (clamped(left), clamped(right))
            let power = Int64((l * l + r * r) * 0.5 * 1_099_511_627_776.0)
            sum += power - powers[slot]
            powers[slot] = power
            slot = (slot + 1) % p.box
            if phase == 0 {
                if let c = p.compressor {
                    var reduction: Float = 0
                    if sum >= c.kneeSum {
                        let over = 10 * log10(sum) - c.threshold
                        if 2 * over > c.knee {
                            reduction = c.slope * over
                        } else if 2 * over >= -c.knee {
                            let k = over + c.knee / 2
                            reduction = c.slope * k * k / (2 * c.knee)
                        }
                        reduction = min(reduction, 20)
                    }
                    reductions[held] = reduction
                    held = (held + 1) % p.holdCount
                    let hold = reductions.max() ?? 0
                    let released = level * c.release - c.step
                    level = hold >= released ? hold : released
                }
                var cut: Float = 0
                if let g = p.noiseGate {
                    var open: Float = 0
                    if sum >= g.thresholdSum {
                        open = g.range
                    } else if sum >= g.floorSum {
                        open =
                            g.range - max(0, min(g.range, (g.threshold - 10 * log10(sum)) * NoiseGateParameters.slope))
                    }
                    openings[gateSlot] = open
                    gateSlot = (gateSlot + 1) % g.holdCount
                    let hold = openings.max() ?? 0
                    let released = opening * g.release - g.step
                    opening = min(hold >= released ? hold : released, g.range)
                    cut = g.range - opening
                }
                previousGain = gain
                let total = level + cut
                if total == 0 {
                    gain = p.unity
                } else {
                    var exponent = (p.makeup - total) * p.exponentScale
                    var one: Int32 = 1
                    vvexpf(&gain, &exponent, &one)
                }
            }
            let grid = Float(CompressorDetector.grid)
            let out = previousGain * ((grid - 1 - Float(phase)) / grid) + gain * ((Float(phase) + 1) / grid)
            phase = (phase + 1) % CompressorDetector.grid
            return out
        }
    }
}
