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

    /// C2 a: at 44.1, 48, and 96 kHz, for 200 seeks off the grid, a cold start at the first grid
    /// frame of the M + G frames before the seek gives the bits of one run from frame 0 at each frame
    /// of a 4,801-frame chunk. Near input: a cold start box + hold frames before a seek differs after
    /// the full-scale burst.
    @Test func theGainForgetsItsStartAfterTheMemory() throws {
        #expect(CompressorDetector.grid == 8)
        let (grid, chunk) = (CompressorDetector.grid, 4_801)
        for rate in Self.rates {
            let parameters = try Self.parameters(100, rate: rate)
            let memory = CompressorDetector.memory(sampleRate: rate)
            let (signal, burstEnd) = Self.bursts(rate: rate)
            let whole = Runner(parameters, rate: rate).run(signal, 0..<signal.count)
            // Amount 100: a makeup of 6 dB and a reduction at the 20 dB cap.
            let capGain = Float(pow(10, (6.0 - 20) / 20))
            #expect(abs((whole.min() ?? 0) - capGain) < 1e-4, "\(rate) Hz: the burst reaches the cap")

            let runner = Runner(parameters, rate: rate)
            let lowest = memory + grid
            var (differ, nearDiffer, seeks) = (0, 0, 0)
            for index in 0..<200 {
                var seek = lowest + index * (signal.count - chunk - lowest) / 200
                if seek % grid == 0 { seek += 3 }
                seeks += 1
                let frames = seek..<(seek + chunk)
                let expected = Array(whole[frames])
                differ += Self.mismatches(runner.coldStart(signal, frames, from: seek - memory), expected)
                if seek >= burstEnd {
                    let near = runner.coldStart(signal, frames, from: seek - 2 * parameters.box)
                    nearDiffer += Self.mismatches(near, expected)
                }
            }
            #expect(differ == 0, "\(rate) Hz: \(differ) of \(seeks * chunk) gains differ after a cold start at M + G")
            #expect(nearDiffer > 0, "\(rate) Hz: a cold start box + hold frames before gives the same gains")
        }
    }

    /// C2 b: pushes of 512, 37, and 4,801 frames give the bits of one run, and the block form in
    /// blocks of each size from 1 to 4,096 gives the bits of the scalar grid form, at grid phase 0
    /// and at phase 5.
    @Test func theGainHasNoReadPattern() throws {
        let rate = 48_000
        let parameters = try Self.parameters(100, rate: rate)
        let signal = Self.shortSignal(rate: rate)
        let range = 0..<signal.count
        for phase in [0, 5] {
            var oracle = ScalarGrid(parameters, phase: phase)
            let expected = range.map { oracle.next(signal.left[$0], signal.right[$0]) }
            let finite = expected.allSatisfy { $0.isFinite }
            #expect(finite, "phase \(phase): the oracle gives finite gains")
            let pushes = Runner(parameters, rate: rate, phase: phase).run(signal, range, pieces: [512, 37, 4_801])
            #expect(Self.mismatches(pushes, expected) == 0, "phase \(phase): pushes of 512, 37, and 4,801 frames")
            var differing: [Int] = []
            let runner = Runner(parameters, rate: rate)
            for size in 1...CompressorDetector.blockLimit {
                runner.detector.reset(phase: phase)
                if Self.mismatches(runner.run(signal, range, pieces: [size]), expected) > 0 { differing.append(size) }
            }
            let sizes = differing.count
            #expect(sizes == 0, "phase \(phase): block sizes differ, the first: \(differing.prefix(5))")
        }
    }

    /// C2 c: M + G is 5,444, 5,919, and 11,767 frames at 44.1, 48, and 96 kHz (a float32 count of
    /// the release map; at 96 kHz the Double count of probe `comp-state` is one frame more), and at
    /// most the free history of the match blocks of a 1x and a 4x read with the EQ of the largest L
    /// of the corners of record 0083.
    @Test func theMemoryFitsTheFreeHistory() throws {
        let wanted = [44_100: 5_444, 48_000: 5_919, 96_000: 11_767]
        for rate in Self.rates {
            let memory = CompressorDetector.memory(sampleRate: rate)
            #expect(memory == wanted[rate], "\(rate) Hz: M + G \(memory)")
            let context = MatchFilter(sampleRate: rate).contextFrames
            // A match block gives taps - 1 = 2 C output frames.
            let block = 2 * context
            var length = 0
            for spec in EQSectionsTests.corners {
                let cut = EQSections(try spec.eq(), sampleRate: rate).impulseResponse(context: context).count
                length = max(length, cut)
            }
            // The read spans of the Player: a 1x chunk of 0.1 s plus 1, and its mix span at 4x.
            let chunk = rate / 10
            for span in [chunk + 1, 4 * chunk + 2] {
                let blocks = (span + length - 1 + block - 1) / block
                let free = blocks * block - span - (length - 1)
                #expect(memory <= free, "\(rate) Hz, span \(span): M + G \(memory) over the free history \(free)")
            }
        }
    }

    /// C2 d: NaN, +inf, and -inf count as power 0: the gains equal the bits of the same input with 0
    /// there. Near input: 9.0 counts as the clamped 8.0, not as 0.
    @Test func aNonFiniteSampleCountsAsSilence() throws {
        let rate = 48_000
        let parameters = try Self.parameters(100, rate: rate)
        var random = SeededGenerator(seed: 9)
        let count = 9_600
        let left = (0..<count).map { _ in Float.random(in: -0.5...0.5, using: &random) }
        let right = (0..<count).map { _ in Float.random(in: -0.5...0.5, using: &random) }
        // (left channel, frame)
        let marks = [(true, 2_001), (false, 3_507), (true, 5_003)]
        func gains(_ value: Float) -> [Float] {
            var signal = Stereo(left: left, right: right)
            for (onLeft, frame) in marks {
                if onLeft { signal.left[frame] = value } else { signal.right[frame] = value }
            }
            return Runner(parameters, rate: rate).run(signal, 0..<count)
        }
        let silent = gains(0)
        for value in [Float.nan, .infinity, -.infinity] {
            let played = gains(value)
            let finite = played.allSatisfy { $0.isFinite }
            #expect(finite, "\(value): finite gains")
            #expect(Self.mismatches(played, silent) == 0, "\(value) counts as 0")
        }
        let nine = gains(9)
        #expect(Self.mismatches(nine, gains(8)) == 0, "9.0 counts as 8.0")
        #expect(Self.mismatches(nine, silent) > 0, "9.0 does not count as 0")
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

    /// C2 b: 10 ms of noise at -20 dBFS RMS, 20 ms of full-scale noise (the cap), 5 ms of digital
    /// silence, and 65 ms of noise at -25 dBFS RMS with a NaN, a +inf, and a -inf sample.
    private static func shortSignal(rate: Int) -> Stereo {
        var random = SeededGenerator(seed: 5)
        var signal = Stereo(left: [], right: [])
        let parts = [(rate / 100, Float(0.173)), (rate / 50, 1), (rate / 200, 0), (rate * 13 / 200, 0.0973)]
        for (frames, peak) in parts {
            for _ in 0..<frames {
                signal.left.append(Float.random(in: -peak...peak, using: &random))
                signal.right.append(Float.random(in: -peak...peak, using: &random))
            }
        }
        let last = signal.count - rate * 13 / 200
        signal.left[last + 101] = .nan
        signal.right[last + 1_007] = .infinity
        signal.left[last + 2_503] = -.infinity
        return signal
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

        /// The largest e and e_g of the last `run`.
        private(set) var largest: CompressorDetector.Largest = (0, 0)

        /// Runs the frames of `range` in pieces of the sizes of `pieces`, in turn. With `keep`, gives
        /// the gain of each frame; else gives no gain (the frames before a piece).
        func run(_ signal: Stereo, _ range: Range<Int>, pieces: [Int] = [.max], keep: Bool = true) -> [Float] {
            var gains = [Float](repeating: .nan, count: keep ? range.count : 0)
            largest = (0, 0)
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
                            largest = (max(largest.compression, piece.compression), max(largest.gate, piece.gate))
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
