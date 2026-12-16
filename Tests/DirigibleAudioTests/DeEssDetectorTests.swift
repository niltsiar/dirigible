import Accelerate
import Foundation
import Testing

@testable import DirigibleAudio

/// The de-ess detector (decision 0086, criteria C2 and C3): the gain of a frame is a function of the
/// M_d frames before it and of the grid phase only, bit for bit, for each block size; M_d fits the
/// compressor lead; a non-finite sample counts as power 0; the cut follows the render rule.
struct DeEssDetectorTests {
    private static let rates = [44_100, 48_000, 96_000, 176_400, 192_000]

    private static func parameters(_ hertz: Int, _ decibels: Int, rate: Int) throws -> DeEssDetector.Parameters {
        try #require(DeEssDetector.Parameters(hertz: hertz, decibels: decibels, sampleRate: rate))
    }

    /// C2 a: at each rate and at the corners 2,000 and 6,000 Hz, for 200 seeks off the grid, a cold
    /// start at the first grid frame of the M_d frames before the seek gives the bits of one run from
    /// frame 0 at each frame of a 4,801-frame chunk. Near input: a cold start M_d / 2 frames before a
    /// seek differs after the full-scale burst.
    @Test func theGainForgetsItsStartAfterTheMemory() throws {
        let (grid, chunk) = (DeEssDetector.grid, 4_801)
        for rate in Self.rates {
            let memory = DeEssDetector.memory(sampleRate: rate)
            let (signal, burstEnd) = Self.voice(rate: rate)
            for hertz in [2_000, 6_000] {
                let runner = Runner(try Self.parameters(hertz, 40, rate: rate), rate: rate)
                let whole = runner.run(signal, 0..<signal.count).gains
                // A cut of 39 dB or more: the full-scale burst of 16 kHz nearly reaches the 40 dB cut.
                #expect((whole.min() ?? 1) < 0.0113, "\(rate) Hz, \(hertz) Hz: the burst drives the cut")

                func coldStart(from first: Int, seek: Int) -> [Float] {
                    runner.detector.reset(phase: 0)
                    let start = min((first + grid - 1) / grid * grid, seek)
                    runner.run(signal, start..<seek, keep: false)
                    return runner.run(signal, seek..<(seek + chunk)).gains
                }
                let lowest = memory + grid
                var seeks = (0..<200).map { index in
                    let seek = lowest + index * (signal.count - chunk - lowest) / 200
                    return seek % grid == 0 ? seek + 3 : seek
                }
                // Cold starts just before the burst end: the split settles while the burst cut ends.
                seeks += [101, 203, 305].map { burstEnd + memory - $0 }
                var differ = 0
                for seek in seeks {
                    let expected = Array(whole[seek..<(seek + chunk)])
                    differ += mismatches(coldStart(from: seek - memory, seek: seek), expected)
                }
                #expect(differ == 0, "\(rate) Hz, \(hertz) Hz: \(differ) gains differ after a cold start at M_d")
                // The cold start of the near input is after the burst end, and the release of the burst
                // goes on past the seek.
                let seek = burstEnd + memory / 2 + 3
                let nearDiffer = mismatches(
                    coldStart(from: seek - memory / 2, seek: seek), Array(whole[seek..<(seek + chunk)]))
                #expect(nearDiffer > 0, "\(rate) Hz, \(hertz) Hz: a cold start M_d / 2 before gives the same gains")
            }
        }
    }

    /// C2 b: the block form in blocks of each size from 1 to 4,096 gives the bits of the scalar grid
    /// form, at grid phase 0 and at phase 5.
    @Test func theBlockFormGivesTheScalarBits() throws {
        let rate = 48_000
        let parameters = try Self.parameters(2_000, 40, rate: rate)
        let signal = Self.shortSignal(rate: rate)
        let range = 0..<signal.count
        for phase in [0, 5] {
            var oracle = ScalarGrid(parameters, phase: phase)
            let expected = range.map { oracle.next(signal.left[$0], signal.right[$0]) }
            #expect(expected.contains { $0 < 0.5 } && expected.contains { $0 == 1 }, "phase \(phase): cuts and no cut")
            var differing: [Int] = []
            let runner = Runner(parameters, rate: rate)
            for size in 1...DeEssDetector.blockLimit {
                runner.detector.reset(phase: phase)
                if mismatches(runner.run(signal, range, pieces: [size]).gains, expected) > 0 { differing.append(size) }
            }
            let sizes = differing.count
            #expect(sizes == 0, "phase \(phase): block sizes differ, the first: \(differing.prefix(5))")
        }
    }

    /// C2 c: M_d is 1,222, 1,330, 2,650, 4,861, and 5,290 frames, at most the compressor M + G of
    /// each rate. K, the ending length of the split, is under the 10 ms box.
    @Test func theMemoryFitsTheCompressorLead() throws {
        let wanted = [44_100: 1_222, 48_000: 1_330, 96_000: 2_650, 176_400: 4_861, 192_000: 5_290]
        for rate in Self.rates {
            let memory = DeEssDetector.memory(sampleRate: rate)
            #expect(memory == wanted[rate], "\(rate) Hz: M_d \(memory)")
            #expect(memory <= CompressorDetector.memory(sampleRate: rate), "\(rate) Hz: M_d over M + G")
        }
        let endings = [(2_000, 48_000, 136), (2_000, 192_000, 542), (6_000, 48_000, 47)]
        for (hertz, rate, wanted) in endings {
            let parameters = try Self.parameters(hertz, 40, rate: rate)
            #expect(parameters.ending == wanted, "\(hertz) Hz at \(rate) Hz: K \(parameters.ending)")
            #expect(parameters.ending < parameters.box)
        }
        #expect(DeEssDetector.Parameters(hertz: 14_399, decibels: 10, sampleRate: 32_000) != nil)
        #expect(DeEssDetector.Parameters(hertz: 14_400, decibels: 10, sampleRate: 32_000) == nil)
    }

    /// The impulse responses of K and S end in exact zeros with no subnormal value, so a design
    /// does no subnormal math.
    @Test func theDesignResponsesHoldNoSubnormal() {
        for rate in Self.rates {
            for (hertz, high) in [(2_000, true), (2_000, false), (6_000, true), (6_000, false)] {
                let section = DeEssDetector.Section(hertz: hertz, sampleRate: rate, high: high)
                for (sections, count) in [(1, 1 << 16), (2, 1 << 15)] {
                    let response = section.impulseResponse(sections: sections, count: count)
                    let subnormals = response.count(where: \.isSubnormal)
                    #expect(subnormals == 0, "\(hertz) Hz at \(rate) Hz, high \(high), \(sections) sections")
                }
            }
        }
    }

    /// C2 d: NaN, +inf, and -inf count as power 0: on a silent left channel, the gains and the right
    /// channel equal the bits of the same input with 0 there, and the left channel is 0 again from the
    /// next piece. Near input: 9.0 counts as the clamped power of 8.0, not as 0.
    @Test func aNonFiniteSampleCountsAsZeroPower() throws {
        let rate = 48_000
        let parameters = try Self.parameters(6_000, 10, rate: rate)
        let count = 9_600
        let vowel = Self.tone(200, peak: 0.1, count: count, rate: rate)
        let high = Self.tone(8_000, peak: 0.3, count: count, rate: rate)
        let right = (0..<count).map { vowel[$0] + ((1_000..<8_000).contains($0) ? high[$0] : 0) }
        let (marks, piece) = ([2_001, 3_507, 5_003], 512)
        func played(_ value: Float) -> (gains: [Float], output: Stereo) {
            var left = [Float](repeating: 0, count: count)
            for frame in marks { left[frame] = value }
            return Runner(parameters, rate: rate).run(Stereo(left: left, right: right), 0..<count, pieces: [piece])
        }
        let silent = played(0)
        #expect(silent.gains.contains { $0 < 0.9 }, "the right channel gets a cut")
        for value in [Float.nan, .infinity, -.infinity] {
            let run = played(value)
            let finite = run.gains.allSatisfy { $0.isFinite }
            #expect(finite, "\(value): finite gains")
            #expect(mismatches(run.gains, silent.gains) == 0, "\(value) counts as power 0")
            #expect(mismatches(run.output.right, silent.output.right) == 0, "\(value): the right channel")
            let after = marks.flatMap { ($0 / piece + 1) * piece..<($0 / piece + 2) * piece }
            let cleared = after.allSatisfy { run.output.left[$0] == 0 }
            #expect(cleared, "\(value): the left channel is 0 from the next piece")
        }
        let huge = played(.greatestFiniteMagnitude)
        let finite = huge.gains.allSatisfy { $0.isFinite }
        #expect(finite, "the largest Float: finite gains")
        #expect(CompressorDetector.power(9, 0.5) == CompressorDetector.power(8, 0.5), "9.0 counts as 8.0")
        #expect(mismatches(played(9).gains, silent.gains) > 0, "9.0 does not count as 0")
    }

    /// C2 d: the four-frame power pass of the split gives `CompressorDetector.power` of each frame, at
    /// each lane and in the tail, for non-finite, clamped, subnormal, and random samples.
    @Test func thePowerPassGivesThePowerOfEachFrame() {
        let specials: [Float] = [
            .nan, -.nan, .infinity, -.infinity, 9, -9, 8, 8.000001, -7.999999, .greatestFiniteMagnitude, 1, -0.0, 0,
            .leastNonzeroMagnitude, -.leastNormalMagnitude, 1e-20,
        ]
        var random = SeededGenerator(seed: 86)
        let left = specials + (0..<200).map { _ in Float.random(in: -10...10, using: &random) }
        let right = Array(left.reversed().dropFirst(3)) + left.prefix(3)
        var wrong: [Int] = []
        let powers = UnsafeMutablePointer<Int64>.allocate(capacity: left.count)
        defer { powers.deallocate() }
        for start in 0..<4 {
            let count = left.count - start
            DeEssDetector.powers(Array(left[start...]), Array(right[start...]), into: powers, count: count)
            wrong += (0..<count).filter { powers[$0] != CompressorDetector.power(left[start + $0], right[start + $0]) }
        }
        #expect(wrong.isEmpty, "frames with another power: \(wrong.prefix(5))")
    }

    /// C3 a: at 48 kHz, 6,000 Hz, and 10 dB, a 10 kHz tone at -20 dBFS gets a cut of 9.0 dB or more in
    /// its steady part, and a 200 Hz vowel after it a cut under 0.1 dB from 150 ms after the tone end.
    /// Near input: a largest cut of 9 dB gives a steady cut under 9.0 dB. C3 b: at a largest cut of
    /// 40 dB, a frame under the knee is the allpass sum of the split within 1e-6, a 10 kHz tone under
    /// -100 dBFS gets no cut, and digital silence stays 0.
    @Test func theCutFollowsTheRender() throws {
        let rate = 48_000
        let toneEnd = rate
        let tone = Self.tone(10_000, peak: 0.1, count: toneEnd, rate: rate)
        let vowel = Self.tone(200, peak: 0.1, count: rate, rate: rate)
        let signal = Stereo(left: tone + vowel, right: tone + vowel)
        func cuts(_ decibels: Int) throws -> [Float] {
            let gains = Runner(try Self.parameters(6_000, decibels, rate: rate), rate: rate)
                .run(signal, 0..<signal.count, pieces: [512]).gains
            return gains.map { -20 * log10($0) }
        }
        let steady = (rate / 10)..<toneEnd
        let ten = try cuts(10)
        #expect((steady.map { ten[$0] }.min() ?? 0) >= 9.0, "the steady cut of the tone")
        #expect(((toneEnd + rate * 15 / 100)..<signal.count).allSatisfy { ten[$0] < 0.1 }, "the vowel after the tone")
        let nine = try cuts(9)
        #expect((steady.map { nine[$0] }.max() ?? 9) < 9.0, "a largest cut of 9 dB")

        let largest = try Self.parameters(6_000, 40, rate: rate)
        let voiced = Runner(largest, rate: rate).run(Stereo(left: vowel, right: vowel), 0..<rate, pieces: [512])
        let allpass = allpassSum([vowel], hertz: 6_000, rate: Double(rate))[0]
        let near = zip(voiced.output.left, allpass).allSatisfy { abs($0 - $1) <= 1e-6 }
        #expect(near, "a frame under the knee is the allpass sum")
        let quiet = Self.tone(10_000, peak: 4.4e-6, count: rate, rate: rate)
        let gated = Runner(largest, rate: rate).run(Stereo(left: quiet, right: quiet), 0..<rate, pieces: [512])
        #expect(gated.gains.allSatisfy { $0 == 1 }, "no cut under -100 dBFS")
        let zeros = [Float](repeating: 0, count: rate)
        let silence = Runner(largest, rate: rate).run(Stereo(left: zeros, right: zeros), 0..<rate, pieces: [512])
        #expect(silence.output.left.allSatisfy { $0 == 0 } && silence.output.right.allSatisfy { $0 == 0 })
    }

    private static func tone(_ hertz: Double, peak: Float, count: Int, rate: Int) -> [Float] {
        (0..<count).map { peak * Float(sin(2 * Double.pi * hertz * Double($0) / Double(rate))) }
    }

    /// C2 a: 3 s of a 200 Hz vowel at -20 dBFS with 8 kHz noise bursts of 30 to 200 ms from -40 to
    /// -3 dBFS, and a full-scale 16 kHz burst of 200 ms from 1.5 s, which ends at `burstEnd`, then
    /// 100 ms of the vowel alone.
    private static func voice(rate: Int) -> (signal: Stereo, burstEnd: Int) {
        var random = SeededGenerator(seed: UInt64(rate))
        let count = 3 * rate
        let vowel = tone(200, peak: 0.1, count: count, rate: rate)
        var signal = Stereo(left: vowel, right: vowel)
        var frame = 0
        while frame < count {
            frame += Int.random(in: (rate / 50)...(rate * 3 / 10), using: &random)
            let length = Int.random(in: (rate * 3 / 100)...(rate / 5), using: &random)
            let peak = pow(10, Float.random(in: -40 ... -3, using: &random) / 20)
            for index in min(frame, count)..<min(frame + length, count) {
                let carrier = peak * Float(sin(2 * Double.pi * 8_000 * Double(index) / Double(rate)))
                signal.left[index] += carrier + Float.random(in: -peak...peak, using: &random) / 4
                signal.right[index] += carrier + Float.random(in: -peak...peak, using: &random) / 4
            }
            frame += length
        }
        let burst = (3 * rate / 2)..<(3 * rate / 2 + rate / 5)
        for index in burst {
            let value = Float(sin(2 * Double.pi * 16_000 * Double(index) / Double(rate)))
            (signal.left[index], signal.right[index]) = (value, value)
        }
        // Only the vowel for 100 ms after the burst, so the release of the burst is the only cut there.
        for index in burst.upperBound..<(burst.upperBound + rate / 10) {
            (signal.left[index], signal.right[index]) = (vowel[index], vowel[index])
        }
        return (signal, burst.upperBound)
    }

    /// C2 b: 10 ms of the vowel, 20 ms of the vowel and a full-scale 8 kHz tone, 5 ms of digital
    /// silence, and 65 ms of the vowel and noise at -25 dBFS.
    private static func shortSignal(rate: Int) -> Stereo {
        var random = SeededGenerator(seed: 5)
        var signal = Stereo(left: [], right: [])
        let parts = [
            (rate / 100, Float(0), Float(0)), (rate / 50, 1, 0), (rate / 200, 0, 0), (rate * 13 / 200, 0, 0.097),
        ]
        for (number, (frames, carrier, noise)) in parts.enumerated() {
            for _ in 0..<frames {
                let time = Double(signal.count) / Double(rate)
                let vowel: Float = number == 2 ? 0 : 0.1 * Float(sin(2 * Double.pi * 200 * time))
                let high = carrier * Float(sin(2 * Double.pi * 8_000 * time))
                let left = noise == 0 ? 0 : Float.random(in: -noise...noise, using: &random)
                let right = noise == 0 ? 0 : Float.random(in: -noise...noise, using: &random)
                signal.left.append(vowel + high + left)
                signal.right.append(vowel + high + right)
            }
        }
        return signal
    }
}

private struct Stereo {
    var left: [Float]
    var right: [Float]
    var count: Int { left.count }
}

/// The frames whose values differ in bits.
private func mismatches(_ played: [Float], _ expected: [Float]) -> Int {
    guard played.count == expected.count else { return max(played.count, expected.count) }
    return zip(played, expected).count { $0.bitPattern != $1.bitPattern }
}

/// A detector with its own scratch, over arrays.
private final class Runner {
    var detector: DeEssDetector
    private let scratch: DeEssDetector.Scratch

    init(_ parameters: DeEssDetector.Parameters, rate: Int, phase: Int = 0) {
        scratch = .allocate(sampleRate: rate)
        detector = DeEssDetector(parameters: parameters, scratch: scratch, phase: phase)
    }

    deinit { scratch.deallocate() }

    /// Runs the frames of `range` in pieces of the sizes of `pieces`, in turn. With `keep`, gives the
    /// gain and the output of each frame; else gives none (the frames before a piece).
    @discardableResult
    func run(_ signal: Stereo, _ range: Range<Int>, pieces: [Int] = [.max], keep: Bool = true)
        -> (gains: [Float], output: Stereo)
    {
        var output = Stereo(left: Array(signal.left[range]), right: Array(signal.right[range]))
        var gains = [Float](repeating: .nan, count: range.count)
        output.left.withUnsafeMutableBufferPointer { left in
            output.right.withUnsafeMutableBufferPointer { right in
                gains.withUnsafeMutableBufferPointer { out in
                    var (done, index) = (0, 0)
                    while done < range.count {
                        let count = min(pieces[index % pieces.count], range.count - done)
                        detector.run(
                            left.baseAddress! + done, right.baseAddress! + done, count: count,
                            gains: keep ? out.baseAddress! + done : nil)
                        (done, index) = (done + count, index + 1)
                    }
                }
            }
        }
        return keep ? (gains, output) : ([], output)
    }
}

/// The scalar grid form of record 0086, one frame at a time, with vForce calls of count 1: the
/// oracle of the block form.
private struct ScalarGrid {
    let parameters: DeEssDetector.Parameters
    var split = [Double](repeating: 0, count: 16)
    var fullPowers: [Int64]
    var highPowers: [Int64]
    var (fullSum, highSum, slot, phase): (Int64, Int64, Int, Int)
    var level: Float = 0
    var (previousGain, gain): (Float, Float) = (1, 1)

    init(_ parameters: DeEssDetector.Parameters, phase: Int) {
        self.parameters = parameters
        fullPowers = [Int64](repeating: 0, count: parameters.box)
        highPowers = fullPowers
        (fullSum, highSum, slot, self.phase) = (0, 0, 0, phase)
    }

    /// One section on one channel, with its state at `split[index]` and `split[index + 1]`.
    private mutating func section(_ c: DeEssDetector.Section, _ index: Int, _ x: Double) -> Double {
        let y = c.b0 * x + split[index]
        split[index] = c.b1 * x - c.a1 * y + split[index + 1]
        split[index + 1] = c.b2 * x - c.a2 * y
        return y
    }

    mutating func next(_ left: Float, _ right: Float) -> Float {
        let p = parameters
        let (highLeft, highRight) = (section(p.high, 0, Double(left)), section(p.high, 8, Double(right)))
        _ = (section(p.high, 2, highLeft), section(p.high, 10, highRight))
        _ = (section(p.low, 6, section(p.low, 4, Double(left))), section(p.low, 14, section(p.low, 12, Double(right))))
        func power(_ l: Float, _ r: Float) -> Int64 {
            func clamped(_ sample: Float) -> Double { Double(sample.isFinite ? min(abs(sample), 8) : 0) }
            let (a, b) = (clamped(l), clamped(r))
            return Int64((a * a + b * b) * 0.5 * 1_099_511_627_776.0)
        }
        let (full, high) = (power(left, right), power(Float(highLeft), Float(highRight)))
        fullSum += full - fullPowers[slot]
        highSum += high - highPowers[slot]
        (fullPowers[slot], highPowers[slot]) = (full, high)
        slot = (slot + 1) % p.box
        if phase == 0 {
            var cut: Float = 0
            if fullSum >= p.gateSum && 10 * highSum > fullSum {
                var ratio = Float(Double(highSum) / Double(fullSum))
                var logged: Float = 0
                var one: Int32 = 1
                vvlog10f(&logged, &ratio, &one)
                cut = min(max((10 * logged + 10) * p.slope, 0), p.decibels)
            }
            let released = level * p.release - p.step
            level = cut >= released ? cut : released
            previousGain = gain
            if level == 0 {
                gain = 1
            } else {
                var exponent = -level * p.exponentScale
                var one: Int32 = 1
                vvexpf(&gain, &exponent, &one)
            }
        }
        let grid = Float(DeEssDetector.grid)
        let out = previousGain * ((grid - 1 - Float(phase)) / grid) + gain * ((Float(phase) + 1) / grid)
        phase = (phase + 1) % DeEssDetector.grid
        return out
    }
}
