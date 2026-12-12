import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The voice match corpus of run 2026-10-14-voice-match: the curves of the p7-older and the
/// interview sessions, and the target powers of both sessions.
enum MatchCorpus {
    static let p7Older = [
        -11.71553498860441, -10.236733733745107, -6.62685850488518, -5.505732114302834, -4.496119946268776,
        -4.626057744897269, 0.07257111927320067, 2.584923593512545, 2.5239286652610153, 4.304207202451182,
        2.94416411612638, 4.3039879209930785, 1.6123395558118483, 2.283058431911857, 5.308232969119775,
        5.39897315692143, 3.853054411978678, 3.1751110533173277, 0.03399707942137981, -7.043268166934378,
        -2.3528668613323283, 1.4372711156916633, 2.5148923359935207, 2.3027570183515427, 0.0,
    ]
    static let interview = [
        -11.242363659000066, -9.838598712039994, -5.669781430633076, -6.470866223153981, -6.112612165650808,
        -4.340792616874141, -0.5598525362754437, 1.561693644585, 2.1086215751329425, 3.579247469493078,
        3.979279958183196, 5.200614274469519, 2.8204670603991944, 3.6257741550888047, 6.6568682797550665,
        6.0005120405760115, 6.040030759680606, 4.906069340682493, 0.030132300110053058, -6.6875522500064815,
        -2.432049793504606, 1.4289000204952238, 2.9500057588070434, 1.9843580224829227, 0.0,
    ]
    static let targetPowers = [
        4186.917307511204, 10551.934397641216, 227753.10099901172, 855696.6767380883, 688672.2315730114,
        273996.7141651619, 229845.5956029608, 196562.65829858385, 278911.50234600325, 271243.5344074503,
        134479.44920844818, 43683.70047865931, 42067.07406703309, 72162.34193181248, 54577.2278985579,
        38601.04330971681, 51656.99213970066, 36896.5107770617, 30623.11414916758, 32605.580586871176,
        11760.348615877561, 5987.61834713653, 1843.711439872363, 884.4176806846745, 190.18477082553298,
    ]

    /// The band gains that the app sends for `curve` at `amount`: `VoiceMatch.gains(at:)`.
    static func gains(_ curve: [Double], amount: Int) throws -> ThirdOctave.Gains {
        let amount = try #require(VoiceMatch.Amount(amount))
        let match = try VoiceMatch(amount: amount, reference: "corpus", curve: curve, targetPowers: targetPowers)
        return match.gains(at: amount)
    }
}

/// One cascade with its own state, run chunk by chunk on two channels in place, as the push runs it.
final class CascadeRun {
    let state = UnsafeMutablePointer<Double>.allocate(capacity: ListenEQ.stateCount)
    var cascade: MatchCascade

    init(_ cascade: MatchCascade) {
        self.cascade = cascade
        state.initialize(repeating: 0, count: ListenEQ.stateCount)
    }

    deinit { state.deallocate() }

    var stateIsZero: Bool { UnsafeBufferPointer(start: state, count: ListenEQ.stateCount).allSatisfy { $0 == 0 } }

    /// Runs the frames of `range` of `left`, and of `right` when it is not nil.
    func run(_ left: inout [Double], _ right: inout [Double]?, _ range: Range<Int>) {
        let mask: UInt32 = (1 << cascade.sectionCount) - 1
        cascade.coefficients.withUnsafeBufferPointer { coefficients in
            left.withUnsafeMutableBufferPointer { left in
                let first = left.baseAddress! + range.lowerBound
                guard right != nil else {
                    ListenEQ.run(
                        coefficients.baseAddress!, mask: mask, state: state, left: first, right: nil,
                        frames: range.count)
                    return
                }
                right!.withUnsafeMutableBufferPointer { right in
                    ListenEQ.run(
                        coefficients.baseAddress!, mask: mask, state: state, left: first,
                        right: right.baseAddress! + range.lowerBound, frames: range.count)
                }
            }
        }
    }

    /// Runs all frames in chunks of `chunk` frames.
    func run(_ left: inout [Double], _ right: inout [Double]?, chunk: Int) {
        for start in stride(from: 0, to: left.count, by: chunk) {
            run(&left, &right, start..<min(start + chunk, left.count))
        }
    }
}

/// The magnitude in dB of `cascade` at `frequency`, from its coefficients.
func cascadeDecibels(_ cascade: MatchCascade, sections: Range<Int>? = nil, at frequency: Double, rate: Double)
    -> Double
{
    let w = 2 * Double.pi * frequency / rate
    let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
    var decibels = 0.0
    let c = cascade.coefficients
    for section in sections ?? 0..<cascade.sectionCount {
        let (b0, b1, b2, a1, a2) = (
            c[5 * section], c[5 * section + 1], c[5 * section + 2], c[5 * section + 3], c[5 * section + 4]
        )
        let (numeratorReal, numeratorImaginary) = (b0 + b1 * c1 + b2 * c2, -(b1 * s1 + b2 * s2))
        let (denominatorReal, denominatorImaginary) = (1 + a1 * c1 + a2 * c2, -(a1 * s1 + a2 * s2))
        decibels +=
            10
            * log10(
                (numeratorReal * numeratorReal + numeratorImaginary * numeratorImaginary)
                    / (denominatorReal * denominatorReal + denominatorImaginary * denominatorImaginary))
    }
    return decibels
}

/// The points f = start x 2^(k/96) under `end`.
private func grid(from start: Double, to end: Double) -> [Double] {
    var points: [Double] = []
    var k = 0.0
    while start * pow(2, k / 96) < end {
        points.append(start * pow(2, k / 96))
        k += 1
    }
    return points
}

private let rates = [44_100.0, 48_000.0, 96_000.0]

/// Criteria C7 a, C7 f, C19, and C20 b of run record-monitor-fader: the minimum-phase match
/// cascade of the record monitor.
struct ListenEQTests {
    /// C7 a: p7-older at amount 75; a sine at each band center under 0.45 x the rate, read after
    /// 0.25 s over 20 whole periods, plays at its band gain within 0.5 dB.
    @Test func theCascadeMeetsTheBandGainsAtEachCenter() throws {
        let gains = try MatchCorpus.gains(MatchCorpus.p7Older, amount: 75)
        var errors: [String] = []
        for rate in rates {
            let cascade = MatchCascade(gains: gains, sampleRate: rate)
            let bands = ThirdOctave.centers.indices.filter { ThirdOctave.centers[$0] < 0.45 * rate }
            #expect(cascade.sectionCount == bands.count, "one section for each band under 0.45 x \(rate) Hz")
            for band in bands {
                let w = 2 * Double.pi * ThirdOctave.centers[band] / rate
                let settle = Int(0.25 * rate)
                let read = Int((20 * rate / ThirdOctave.centers[band]).rounded())
                var left = (0..<settle + read).map { sin(w * Double($0)) }
                var right: [Double]? = nil
                CascadeRun(cascade).run(&left, &right, chunk: 512)
                var (real, imaginary) = (0.0, 0.0)
                for frame in settle..<settle + read {
                    real += left[frame] * cos(w * Double(frame))
                    imaginary += left[frame] * sin(w * Double(frame))
                }
                let played = 20 * log10(2 * (real * real + imaginary * imaginary).squareRoot() / Double(read))
                let error = played - gains.decibels[band]
                if abs(error) > 0.5 {
                    errors.append("\(rate) Hz, \(ThirdOctave.centers[band]) Hz: \(String(format: "%+.3f", error)) dB")
                }
            }
        }
        #expect(errors.isEmpty, "\(errors)")
    }

    /// C19 a to d: the corpus curves at amounts 75 and 100, against `MatchFilter.gain(at:of:)` on
    /// the 1/96-octave grid from 63 Hz to 0.45 x the rate.
    @Test func theCascadeMeetsTheCurveOnADenseGrid() throws {
        var errors: [String] = []
        var worst = (peak: 0.0, rms: 0.0, band: 0.0, top: -Double.infinity)
        for rate in rates {
            let filter = MatchFilter(sampleRate: Int(rate))
            for (name, curve) in [("p7-older", MatchCorpus.p7Older), ("interview", MatchCorpus.interview)] {
                for amount in [75, 100] {
                    let gains = try MatchCorpus.gains(curve, amount: amount)
                    let cascade = MatchCascade(gains: gains, sampleRate: rate)
                    let points = grid(from: 63, to: 0.45 * rate)
                    let played = points.map { cascadeDecibels(cascade, at: $0, rate: rate) }
                    let wanted = points.map { filter.gain(at: $0, of: gains) }
                    let differences = zip(played, wanted).map { $0 - $1 }
                    let peak = differences.map(abs).max()!
                    let rms = (differences.map { $0 * $0 }.reduce(0, +) / Double(points.count)).squareRoot()
                    var band = 0.0
                    for index in ThirdOctave.centers.indices where ThirdOctave.centers[index] < 0.45 * rate {
                        let edges = ThirdOctave.edges(of: index)
                        let inside = grid(from: edges.lower, to: min(edges.upper, 0.45 * rate))
                        let power = { (decibels: [Double]) in decibels.map { pow(10, $0 / 10) }.reduce(0, +) }
                        let cascadePower = power(inside.map { cascadeDecibels(cascade, at: $0, rate: rate) })
                        let curvePower = power(inside.map { filter.gain(at: $0, of: gains) })
                        band = max(band, abs(10 * log10(cascadePower / curvePower)))
                    }
                    let top = played.max()! - gains.decibels.max()!
                    worst = (max(worst.peak, peak), max(worst.rms, rms), max(worst.band, band), max(worst.top, top))
                    let label = "\(name) at \(amount), \(rate) Hz"
                    if peak > 2.7 { errors.append("\(label): peak \(String(format: "%.3f", peak)) dB") }
                    if rms > 0.6 { errors.append("\(label): rms \(String(format: "%.3f", rms)) dB") }
                    if band > 1.9 { errors.append("\(label): band power \(String(format: "%.3f", band)) dB") }
                    if top > 0.1 { errors.append("\(label): top \(String(format: "%+.3f", top)) dB") }
                }
            }
        }
        print(
            "ListenEQTests C19: peak \(String(format: "%.4f", worst.peak)) dB, rms \(String(format: "%.4f", worst.rms)) "
                + "dB, band power \(String(format: "%.4f", worst.band)) dB, top \(String(format: "%+.4f", worst.top)) dB"
        )
        #expect(errors.isEmpty, "\(errors)")
    }

    /// C19 e: the stress curve of +12 and -12 dB in turn over the 25 bands, as raw band gains and
    /// as a match at amount 100 with its loudness offset. Each section setting (the gain of the
    /// section at its own center) stays within +-24 dB, and the cascade top on the grid is at most
    /// 0.1 dB over the largest band gain. C20 b: each pole radius r = sqrt(a2) takes more than
    /// `ListenEQ.chunkLimit` frames to take a state value from the flush limit to the smallest
    /// normal Double, so the flush after each chunk leaves no subnormal state.
    @Test func anExtremeCurveStaysBounded() throws {
        let zigzag = (0..<ThirdOctave.bandCount).map { $0.isMultiple(of: 2) ? 12.0 : -12.0 }
        let curves = [
            ("raw", try #require(ThirdOctave.Gains(decibels: zigzag))),
            ("match at 100", try MatchCorpus.gains(zigzag, amount: 100)),
        ]
        var errors: [String] = []
        for rate in rates {
            for (name, gains) in curves {
                let cascade = MatchCascade(gains: gains, sampleRate: rate)
                let settings = (0..<cascade.sectionCount).map {
                    cascadeDecibels(cascade, sections: $0..<$0 + 1, at: ThirdOctave.centers[$0], rate: rate)
                }
                let largest = settings.map(abs).max()!
                let top =
                    grid(from: 63, to: 0.45 * rate).map { cascadeDecibels(cascade, at: $0, rate: rate) }.max()!
                    - gains.decibels.max()!
                if !(largest <= 24 + 1e-9) {
                    errors.append("\(name), \(rate) Hz: setting \(String(format: "%.3f", largest)) dB")
                }
                if !(top <= 0.1) { errors.append("\(name), \(rate) Hz: top \(String(format: "%+.3f", top)) dB") }
                let flushFrames = (0..<cascade.sectionCount).map { section in
                    let a2 = cascade.coefficients[MatchCascade.coefficientCount * section + 4]
                    return log(ListenEQ.flushLimit / Double.leastNormalMagnitude) / -log(a2.squareRoot())
                }.min()!
                if !(flushFrames > Double(ListenEQ.chunkLimit)) {
                    errors.append("\(name), \(rate) Hz: flush margin \(String(format: "%.0f", flushFrames)) frames")
                }
            }
        }
        #expect(errors.isEmpty, "\(errors)")
    }

    /// C7 f: an amount change and a new curve switch the coefficients at a chunk and keep the
    /// state. The output equals, within 1e-6, a plain cascade that runs the old coefficients up to
    /// the change and the new ones from it, on each of two channels.
    @Test func anAmountChangeKeepsTheState() throws {
        let rate = 48_000.0
        let design = { (curve: [Double], amount: Int) in
            MatchCascade(gains: try MatchCorpus.gains(curve, amount: amount), sampleRate: rate)
        }
        let cases = [
            ("75 to 76", try design(MatchCorpus.p7Older, 75), try design(MatchCorpus.p7Older, 76)),
            ("75 to 100", try design(MatchCorpus.p7Older, 75), try design(MatchCorpus.p7Older, 100)),
            ("new curve", try design(MatchCorpus.p7Older, 75), try design(MatchCorpus.interview, 75)),
        ]
        let change = 47 * 512
        let frames = change + 19 * 512
        let tone = { (parts: [(Double, Double)]) in
            (0..<frames).map { frame in
                parts.reduce(0.0) { $0 + $1.0 * sin(2 * Double.pi * $1.1 * Double(frame) / rate) }
            }
        }
        let leftInput = tone([(0.25, 110), (0.2, 1000), (0.15, 3150), (0.1, 5000)])
        let rightInput = tone([(0.3, 250), (0.2, 6300)])
        for (name, old, new) in cases {
            var left = leftInput
            var right: [Double]? = rightInput
            let run = CascadeRun(old)
            for start in stride(from: 0, to: frames, by: 512) {
                if start == change { run.cascade = new }
                run.run(&left, &right, start..<start + 512)
            }
            let difference = { (output: [Double], input: [Double]) in
                zip(output, plainCascade(input, old, new, change: change)).map { abs($0 - $1) }.max()!
            }
            let (leftDifference, rightDifference) = (difference(left, leftInput), difference(right!, rightInput))
            #expect(leftDifference <= 1e-6 && rightDifference <= 1e-6, "\(name): \(leftDifference), \(rightDifference)")
        }
    }

    /// C20 b: p7-older at amount 100 at 48 kHz, 0.1 s of noise then exact zeros. After 1 s of
    /// zeros every state value is 0; after 0.4 s one at least is not 0, so the flush cuts no live
    /// tail.
    @Test func aSilentTrackLeavesNoSubnormalState() throws {
        let rate = 48_000.0
        let run = CascadeRun(
            MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 100), sampleRate: rate))
        let noise = { (seed: UInt64) in
            var value = seed
            return (0..<4800).map { _ in
                value = (1_103_515_245 * value + 12345) % (1 << 31)
                return 0.3 * (2 * Double(value) / Double(1 << 31) - 1)
            }
        }
        var left = noise(12345)
        var right: [Double]? = noise(54321)
        run.run(&left, &right, chunk: 480)
        // The cascade runs in place, so each chunk gets new zeros.
        let silence = { (chunks: Range<Int>) in
            for _ in chunks {
                var (left, right): ([Double], [Double]?) = (
                    [Double](repeating: 0, count: 480), [Double](repeating: 0, count: 480)
                )
                run.run(&left, &right, 0..<480)
            }
        }
        silence(0..<40)
        #expect(!run.stateIsZero, "after 0.4 s of zeros the tail still rings")
        silence(40..<100)
        #expect(run.stateIsZero, "after 1 s of zeros each state value is 0")
    }

    /// C20 b: one NaN frame on the left and one infinite frame on the right make the frames after
    /// them in that chunk not finite. The next chunk of a clean sine plays finite frames on both
    /// channels.
    @Test func aChunkAfterANonFiniteFramePlaysFiniteFrames() throws {
        let rate = 48_000.0
        let run = CascadeRun(
            MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 75), sampleRate: rate))
        let tone = (0..<1024).map { 0.25 * sin(2 * Double.pi * 1000 * Double($0) / rate) }
        var left = tone
        var right: [Double]? = tone
        left[100] = .nan
        right![200] = .infinity
        run.run(&left, &right, chunk: 512)
        let bad = !left[511].isFinite && !right![511].isFinite
        let finite = left[512...].allSatisfy(\.isFinite) && right![512...].allSatisfy(\.isFinite)
        #expect(bad, "control: the chunk with the bad frames ends with frames that are not finite")
        #expect(finite, "C20 b: the chunk after a NaN and an infinite frame plays frames that are not finite")
    }

    /// C11 e of run track-eq (decision 0083 D5): each corner EQ of C5 a, and the high peaks with the
    /// smallest pole radius of the D1 ranges (0.0536 at a quarter of 44.1 and 48 kHz), in the EQ
    /// slots on two channels at 44.1, 48, and 96 kHz. The state rings after the first chunk of
    /// noise, and after 0.1 s of noise, 1 s of zeros leaves each state value 0.
    @Test func anEQCornerLeavesNoSubnormalState() throws {
        let smallest = [Spec(high: (11_025, -1, 50)), Spec(high: (12_000, -1, 50)), Spec(high: (16_000, 1, 50))]
        var problems: [String] = []
        for rate in [44_100, 48_000, 96_000] {
            for spec in EQSectionsTests.corners + smallest {
                let sections = EQSections(try spec.eq(), sampleRate: rate)
                var coefficients = [Double](repeating: 0, count: ListenEQ.slotLimit * MatchCascade.coefficientCount)
                var mask: UInt32 = 0
                for case (let offset, let section?) in sections.slots.enumerated() {
                    let first = MatchCascade.coefficientCount * (ListenEQ.eqSlot + offset)
                    coefficients.replaceSubrange(
                        first..<first + 5, with: [section.b0, section.b1, section.b2, section.a1, section.a2])
                    mask |= 1 << (ListenEQ.eqSlot + offset)
                }
                let state = UnsafeMutablePointer<Double>.allocate(capacity: ListenEQ.stateCount)
                defer { state.deallocate() }
                state.initialize(repeating: 0, count: ListenEQ.stateCount)
                let frames = rate / 10 + rate
                var left = lcgNoise(rate / 10, seed: 12345) + [Double](repeating: 0, count: rate)
                var right = lcgNoise(rate / 10, seed: 54321) + [Double](repeating: 0, count: rate)
                var rings = false
                coefficients.withUnsafeBufferPointer { coefficients in
                    left.withUnsafeMutableBufferPointer { left in
                        right.withUnsafeMutableBufferPointer { right in
                            for first in stride(from: 0, to: frames, by: ListenEQ.chunkLimit) {
                                ListenEQ.run(
                                    coefficients.baseAddress!, mask: mask, state: state,
                                    left: left.baseAddress! + first, right: right.baseAddress! + first,
                                    frames: min(ListenEQ.chunkLimit, frames - first))
                                if first == 0 { rings = (0..<ListenEQ.stateCount).contains { state[$0] != 0 } }
                            }
                        }
                    }
                }
                let zero = (0..<ListenEQ.stateCount).allSatisfy { state[$0] == 0 }
                if !rings || !zero { problems.append("\(rate) Hz, \(spec): rings \(rings), 0 after 1 s \(zero)") }
            }
        }
        #expect(problems.isEmpty, "C11 e: \(problems.count) EQ designs: \(problems.prefix(3))")
    }
}

/// `frames` values of the noise of `aSilentTrackLeavesNoSubnormalState`, from -0.3 to 0.3.
private func lcgNoise(_ frames: Int, seed: UInt64) -> [Double] {
    var value = seed
    return (0..<frames).map { _ in
        value = (1_103_515_245 * value + 12345) % (1 << 31)
        return 0.3 * (2 * Double(value) / Double(1 << 31) - 1)
    }
}

/// A transposed direct form II cascade frame by frame with no flush: `old` up to frame `change`,
/// then `new`.
private func plainCascade(_ input: [Double], _ old: MatchCascade, _ new: MatchCascade, change: Int) -> [Double] {
    var state = [Double](repeating: 0, count: 2 * MatchCascade.sectionLimit)
    return input.indices.map { frame in
        let cascade = frame < change ? old : new
        let c = cascade.coefficients
        var x = input[frame]
        for section in 0..<cascade.sectionCount {
            let y = c[5 * section] * x + state[2 * section]
            state[2 * section] = c[5 * section + 1] * x - c[5 * section + 3] * y + state[2 * section + 1]
            state[2 * section + 1] = c[5 * section + 2] * x - c[5 * section + 4] * y
            x = y
        }
        return x
    }
}
