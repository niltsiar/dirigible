import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The noise gate part of the detector (decision 0088 D2 to D4, criteria C2 a to d and C3 a to c):
/// the gate forgets its start, a start gives the zero state, the block form gives the scalar bits,
/// the gate memory fits the compressor lead, a gate that does not cut keeps the compressor bits,
/// and the gate cuts a pause and opens at once.
extension CompressorDetectorTests {
    /// A noise gate at `threshold` dBFS and `range` dB, alone or with the compressor at amount 100.
    private static func gate(
        rate: Int, compressed: Bool, threshold: Int = -55, range: Int = 20
    ) throws -> CompressorDetector.Parameters {
        let curve = compressed ? try TrackCompressor.Amount(100).curve : nil
        let gate = try #require(NoiseGate(threshold: threshold, range: range))
        return try #require(CompressorDetector.Parameters(curve: curve, noiseGate: gate, sampleRate: rate))
    }

    /// C2 a: at 44.1, 48, 96, 176.4, and 192 kHz, for the noise gate alone and with the compressor,
    /// for 200 seeks off the grid, a cold start at the first grid frame of the M + G frames before
    /// the seek gives the bits of one run from frame 0 at each frame of a 4,801-frame chunk. Near
    /// input: a cold start (M + G) / 4 frames before a seek differs.
    @Test func theGateForgetsItsStartAfterTheMemory() throws {
        let (grid, chunk) = (CompressorDetector.grid, 4_801)
        for rate in [44_100, 48_000, 96_000, 176_400, 192_000] {
            let memory = CompressorDetector.memory(sampleRate: rate)
            let (signal, _) = Self.speech(rate: rate)
            for compressed in [false, true] {
                let parameters = try Self.gate(rate: rate, compressed: compressed)
                let whole = Runner(parameters, rate: rate).run(signal, 0..<signal.count)
                let runner = Runner(parameters, rate: rate)
                func coldStart(from first: Int, seek: Int) -> [Float] {
                    runner.detector.reset(phase: 0)
                    let start = min((first + grid - 1) / grid * grid, seek)
                    _ = runner.run(signal, start..<seek, keep: false)
                    return runner.run(signal, seek..<(seek + chunk))
                }
                let lowest = memory + grid
                var (differ, nearDiffer) = (0, 0)
                for index in 0..<200 {
                    var seek = lowest + index * (signal.count - chunk - lowest) / 200
                    if seek % grid == 0 { seek += 3 }
                    let expected = Array(whole[seek..<(seek + chunk)])
                    differ += Self.mismatches(coldStart(from: seek - memory, seek: seek), expected)
                    nearDiffer += Self.mismatches(coldStart(from: seek - memory / 4, seek: seek), expected)
                }
                let name = "\(rate) Hz, compressor \(compressed)"
                #expect(differ == 0, "\(name): \(differ) of \(200 * chunk) gains differ after a cold start at M + G")
                #expect(nearDiffer > 0, "\(name): a cold start (M + G) / 4 frames before gives the same gains")
            }
        }
    }

    /// C2 a: a detector that ran up to the end of the full-scale burst and then gets `reset(phase:)`
    /// gives the gains of a new detector from its first frame, bit for bit, on the next 4,801
    /// frames, a pause. Near input: the same detector with no reset differs in the first 50 ms.
    @Test func aStartGivesTheZeroStateOfEachPart() throws {
        let rate = 48_000
        let (signal, burstEnd) = Self.speech(rate: rate)
        let after = burstEnd..<(burstEnd + 4_801)
        for compressed in [false, true] {
            let parameters = try Self.gate(rate: rate, compressed: compressed)
            let expected = Runner(parameters, rate: rate).run(signal, after)
            let (used, goesOn) = (Runner(parameters, rate: rate), Runner(parameters, rate: rate))
            for runner in [used, goesOn] { _ = runner.run(signal, 0..<burstEnd, keep: false) }
            used.detector.reset(phase: 0)
            let restarted = used.run(signal, after)
            #expect(Self.mismatches(restarted, expected) == 0, "compressor \(compressed): a reset keeps a state")
            let first = Array(expected.prefix(rate / 20))
            let kept = goesOn.run(signal, burstEnd..<(burstEnd + rate / 20))
            #expect(Self.mismatches(kept, first) > 0, "compressor \(compressed): no reset gives the same gains")
        }
    }

    /// C2 b: pushes of 512, 37, and 4,801 frames give the bits of the scalar grid form for the noise
    /// gate alone and with the compressor at grid phases 0 and 5, and the block form with both parts
    /// in blocks of each size from 1 to 4,096 at phase 5 gives the bits too.
    @Test func theBlockFormGivesTheScalarBits() throws {
        let rate = 48_000
        let signal = Self.gateSignal()
        let range = 0..<signal.count
        for compressed in [false, true] {
            let parameters = try Self.gate(rate: rate, compressed: compressed)
            for phase in [0, 5] {
                var oracle = ScalarGrid(parameters, phase: phase)
                let expected = range.map { oracle.next(signal.left[$0], signal.right[$0]) }
                let name = "compressor \(compressed), phase \(phase)"
                let unity = parameters.unity
                let released = expected.contains { $0 <= unity * 0.25 }
                let partial = expected.contains { abs($0 / unity - 0.501) < 0.002 }
                #expect(released && partial, "\(name): the oracle has a cut of 12 dB or more and one of 6 dB")
                let pushes = Runner(parameters, rate: rate, phase: phase).run(signal, range, pieces: [512, 37, 4_801])
                #expect(Self.mismatches(pushes, expected) == 0, "\(name): pushes of 512, 37, and 4,801 frames")
                guard compressed && phase == 5 else { continue }
                var differing: [Int] = []
                let runner = Runner(parameters, rate: rate)
                for size in 1...CompressorDetector.blockLimit {
                    runner.detector.reset(phase: phase)
                    if Self.mismatches(runner.run(signal, range, pieces: [size]), expected) > 0 {
                        differing.append(size)
                    }
                }
                let sizes = differing.count
                #expect(sizes == 0, "\(name): block sizes differ, the first: \(differing.prefix(5))")
            }
        }
    }

    /// C2 c: M_g is 5,411, 5,884, 11,697, 21,434, and 23,324 frames at 44.1, 48, 96, 176.4, and
    /// 192 kHz (decision 0088 D4), and at most M + G at each rate from 8 to 192 kHz. M_g is the
    /// memory at the largest range of `NoiseGate.ranges`, and that range is at most the cap, so a
    /// wider stored range fails this test, not a play. Near input: a largest range of 24 dB gives
    /// 6,114 frames at 48 kHz, over M + G.
    @Test func theGateMemoryFitsTheCompressorLead() {
        #expect(
            Float(NoiseGate.ranges.upperBound) <= CompressorDetector.cap,
            "the largest range \(NoiseGate.ranges.upperBound) dB is over the cap")
        let wanted = [44_100: 5_411, 48_000: 5_884, 96_000: 11_697, 176_400: 21_434, 192_000: 23_324]
        for (rate, frames) in wanted.sorted(by: { $0.key < $1.key }) {
            let memory = CompressorDetector.gateMemory(sampleRate: rate)
            #expect(memory == frames, "\(rate) Hz: M_g \(memory)")
        }
        let rates = Array(stride(from: 8_000, through: 192_000, by: 100)) + [11_025, 22_050, 44_100, 88_200, 176_400]
        let over = rates.filter {
            CompressorDetector.gateMemory(sampleRate: $0) > CompressorDetector.memory(sampleRate: $0)
        }
        #expect(over.isEmpty, "M_g is over M + G at \(over.prefix(5))")
        let rate = 48_000
        let near =
            rate / 100 + rate / 20 - 2
            + CompressorDetector.releaseFrames(from: 24, tau: CompressorDetector.gateTau, sampleRate: rate) + 64
            + CompressorDetector.grid
        #expect(near == 6_114 && near > CompressorDetector.memory(sampleRate: rate), "the 24 dB near input: \(near)")
    }

    /// C2 d: on a signal whose box level is over the threshold at each grid frame, the noise gate
    /// with the compressor gives the bits of the compressor alone, and the noise gate alone gives a
    /// gain of exactly 1.0 and a largest cut of 0.
    @Test func aGateThatDoesNotCutKeepsTheCompressorBits() throws {
        let rate = 48_000
        // A 200 Hz tone whose amplitude moves from 0.05 to 0.9: the box level is -36 dBFS or more.
        var signal = Stereo(left: [], right: [])
        for index in 0..<rate {
            let time = Double(index) / Double(rate)
            let tone = (0.475 + 0.425 * sin(2 * Double.pi * 1.3 * time)) * cos(2 * Double.pi * 200 * time)
            signal.left.append(Float(tone))
            signal.right.append(Float(0.8 * tone))
        }
        let range = 0..<signal.count
        let compressor = try #require(
            CompressorDetector.Parameters(
                curve: try TrackCompressor.Amount(100).curve, noiseGate: nil, sampleRate: rate))
        let alone = Runner(compressor, rate: rate).run(signal, range)
        let compresses = alone.contains { $0 < compressor.unity * 0.5 }
        #expect(compresses, "the compressor reduces the loud part by more than 6 dB")
        let both = Runner(try Self.gate(rate: rate, compressed: true), rate: rate).run(signal, range)
        #expect(Self.mismatches(both, alone) == 0, "the noise gate changes the compressor gains")
        let gateOnly = Runner(try Self.gate(rate: rate, compressed: false), rate: rate)
        let gains = gateOnly.run(signal, range)
        let unity = gains.allSatisfy { $0 == 1 }
        #expect(unity, "a gate alone that does not cut gives other gains than 1.0: \(gains.min() ?? 0)")
        #expect(gateOnly.largest.gate == 0, "the largest cut is \(gateOnly.largest.gate)")
    }

    /// C3 a to c, at 48 kHz, -55 dBFS, and 20 dB: after 0.5 s of a -20 dBFS tone, -70 dBFS noise
    /// gets a cut of 19 dB or more from 150 ms after the tone end (near input: range 12 stays at 12
    /// dB); a steady tone at -54 dBFS gets no cut, and at -57 dBFS a cut of 6.0 dB; after 0.5 s of
    /// noise, a -20 dBFS tone gets a cut under 0.1 dB from 2 ms after its start.
    @Test func theGateCutsAPauseAndOpensAtOnce() throws {
        let rate = 48_000
        func cuts(_ signal: Stereo, range: Int = 20, from first: Int) throws -> (cuts: [Float], largest: Float) {
            let runner = Runner(try Self.gate(rate: rate, compressed: false, range: range), rate: rate)
            _ = runner.run(signal, 0..<first, keep: false)
            let gains = runner.run(signal, first..<signal.count)
            return (gains.map { -20 * log10($0) }, runner.largest.gate)
        }
        let half = rate / 2
        let pause = Self.tone(frames: half, decibels: -20) + Self.noise(frames: half, decibels: -70, seed: 1)
        let closed = try cuts(pause, from: half + rate * 15 / 100)
        let least = closed.cuts.min() ?? 0
        #expect(least >= 19, "C3 a: the pause from 150 ms after the tone gets \(least) dB")
        #expect(closed.largest >= 19.99 && closed.largest <= 20, "C3 a: the largest cut is \(closed.largest) dB")
        let twelve = try cuts(pause, range: 12, from: half)
        let most = twelve.cuts.max() ?? 0
        #expect(most <= 12.0001 && twelve.largest <= 12, "C3 a: range 12 cuts \(most) dB, largest \(twelve.largest)")

        let over = try cuts(Self.tone(frames: half, decibels: -54), from: half - rate / 5)
        #expect(over.cuts.allSatisfy { $0 == 0 } && over.largest == 0, "C3 b: -54 dBFS gets \(over.cuts.max() ?? 0) dB")
        let under = try cuts(Self.tone(frames: half, decibels: -57), from: half - rate / 5)
        let spread = (under.cuts.min() ?? 0, under.cuts.max() ?? 0)
        #expect(abs(spread.0 - 6) <= 0.01 && abs(spread.1 - 6) <= 0.01, "C3 b: -57 dBFS gets \(spread) dB")

        let opens = Self.noise(frames: half, decibels: -70, seed: 2) + Self.tone(frames: rate / 5, decibels: -20)
        let open = try cuts(opens, from: half + rate / 500)
        let largest = open.cuts.max() ?? 0
        #expect(largest < 0.1, "C3 c: the tone from 2 ms after its start gets \(largest) dB")
    }

    /// A 48 kHz 200 Hz tone of `decibels` dBFS RMS on both channels: a 10 ms box holds two periods.
    private static func tone(frames: Int, decibels: Double) -> Stereo {
        let amplitude = 2.0.squareRoot() * pow(10, decibels / 20)
        let samples = (0..<frames).map { Float(amplitude * sin(2 * Double.pi * 200 * Double($0) / 48_000)) }
        return Stereo(left: samples, right: samples)
    }

    /// Uniform noise of `decibels` dBFS RMS on each channel.
    private static func noise(frames: Int, decibels: Double, seed: UInt64) -> Stereo {
        var random = SeededGenerator(seed: seed)
        // Uniform noise of peak p has an RMS of p / sqrt(3).
        let peak = Float(pow(10, decibels / 20) * 3.0.squareRoot())
        let left = (0..<frames).map { _ in Float.random(in: -peak...peak, using: &random) }
        let right = (0..<frames).map { _ in Float.random(in: -peak...peak, using: &random) }
        return Stereo(left: left, right: right)
    }

    /// C2 a: 3 s of speech-like bursts of a 200 Hz tone at -30 dBFS, 50 to 400 ms long, with pauses
    /// of noise at -70 dBFS, 20 to 600 ms long, and a full-scale burst of 200 ms from 1.5 s, which
    /// ends at `burstEnd`, before a pause of 300 ms.
    static func speech(rate: Int) -> (signal: Stereo, burstEnd: Int) {
        var random = SeededGenerator(seed: UInt64(rate) + 88)
        let count = 3 * rate
        let amplitude = Float(2.0.squareRoot() * pow(10, -30.0 / 20))
        let peak = Float(pow(10, -70.0 / 20) * 3.0.squareRoot())
        var signal = Stereo(left: [], right: [])
        var talking = false
        while signal.count < count {
            let length =
                talking
                ? Int.random(in: (rate / 20)...(rate * 2 / 5), using: &random)
                : Int.random(in: (rate / 50)...(rate * 3 / 5), using: &random)
            for _ in 0..<length {
                let time = Double(signal.count) / Double(rate)
                let sample = talking ? amplitude * Float(sin(2 * Double.pi * 200 * time)) : 0
                signal.left.append(sample + (talking ? 0 : Float.random(in: -peak...peak, using: &random)))
                signal.right.append(sample + (talking ? 0 : Float.random(in: -peak...peak, using: &random)))
            }
            talking.toggle()
        }
        signal.left.removeLast(signal.count - count)
        signal.right.removeLast(signal.right.count - count)
        let (burst, end) = (3 * rate / 2, 3 * rate / 2 + rate / 5)
        for index in burst..<(end + rate * 3 / 10) {
            let loud = index < end
            let level = loud ? 1 : peak
            signal.left[index] = Float.random(in: -level...level, using: &random)
            signal.right[index] = Float.random(in: -level...level, using: &random)
        }
        return (signal, end)
    }

    /// C2 b at 48 kHz: 15 ms of a -20 dBFS tone, 90 ms of noise at -70 dBFS (the hold and a part of
    /// the release), 20 ms of a -57 dBFS tone (a cut of 6 dB), 10 ms of noise at 0 dBFS RMS with a
    /// NaN and a +inf sample, and 15 ms of noise at -70 dBFS.
    private static func gateSignal() -> Stereo {
        let rate = 48_000
        var signal =
            tone(frames: rate * 15 / 1_000, decibels: -20) + noise(frames: rate * 9 / 100, decibels: -70, seed: 3)
        signal = signal + tone(frames: rate / 50, decibels: -57) + noise(frames: rate / 100, decibels: 0, seed: 4)
        signal.left[signal.count - 101] = .nan
        signal.right[signal.count - 307] = .infinity
        return signal + noise(frames: rate * 15 / 1_000, decibels: -70, seed: 5)
    }
}

extension CompressorDetectorTests.Stereo {
    static func + (first: Self, second: Self) -> Self {
        Self(left: first.left + second.left, right: first.right + second.right)
    }
}
