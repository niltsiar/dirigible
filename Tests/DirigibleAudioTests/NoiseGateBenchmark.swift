import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C2 e of run track-gate, in an optimized build (`scripts/bench.sh NoiseGateBenchmark`): the
/// detector of 8 stereo tracks with the compressor at amount 100, alone and with a noise gate at
/// -55 dBFS and 20 dB, timed in turn in one run, on a loud input (sines of amplitude 0.5) and a
/// zone input (noise at -58 dBFS RMS). A Player chunk of 1x with the M + G lead (10,720 frames at
/// 48 kHz): the gate p95 is at most the compressor p95 plus 0.25 ms. A push of 512 frames at 48 and
/// at 192 kHz: the gate p99 is at most the compressor p99 plus 0.04 ms. Both with no allocation. A
/// debug build only prints the times and the allocation count.
struct NoiseGateBenchmark {
    static let tracks = 8
    #if DEBUG
        static let (chunks, pushes) = (5, 100)
    #else
        static let (chunks, pushes) = (300, 10_000)
    #endif

    enum Input: String, CaseIterable {
        case loud, zone
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aChunkWithTheNoiseGateCostsLittleMore() throws {
        let rate = 48_000
        let (lead, chunk) = (CompressorDetector.memory(sampleRate: rate), rate / 10 + 1)
        #expect(lead + chunk == 10_720)
        for input in Input.allCases {
            let (times, mallocs) = try Self.time(input, rate: rate, count: Self.chunks, frames: lead + chunk) {
                detector, left, right, gains in
                detector.reset(phase: 0)
                detector.run(left, right, count: lead, gains: nil)
                detector.run(left + lead, right + lead, count: chunk, gains: gains)
            }
            let (compressor, gate) = (
                times.compressor[times.compressor.count * 95 / 100], times.gate[times.gate.count * 95 / 100]
            )
            for (name, sorted) in [("compressor", times.compressor), ("noise gate", times.gate)] {
                let (p50, p95) = (sorted[sorted.count / 2], sorted[sorted.count * 95 / 100])
                print("NoiseGateBenchmark \(input.rawValue) chunk, \(name): p50 \(p50), p95 \(p95)")
            }
            let added = (gate - compressor) / .microseconds(1)
            print(
                "bench report: C2 e \(input.rawValue) chunk: the noise gate adds \(added) us to the p95, bound 250 us")
            Self.expectNoAllocation(mallocs, "the \(input.rawValue) chunk")
            expectWithinBudget(
                gate, compressor + .microseconds(250), "C2 e: the \(input.rawValue) chunk p95 is \(gate)")
        }
        print("NoiseGateBenchmark chunk: CPU \(ListenPushBenchmark.cpu)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aPushWithTheNoiseGateCostsLittleMore() throws {
        let frames = ListenEQ.chunkLimit
        for rate in [48_000, 192_000] {
            for input in Input.allCases {
                var round = 0
                let (times, mallocs) = try Self.time(input, rate: rate, count: Self.pushes, frames: 64 * frames) {
                    detector, left, right, gains in
                    let offset = (round / (2 * Self.tracks)) % 64 * frames
                    round += 1
                    detector.run(left + offset, right + offset, count: frames, gains: gains)
                }
                let (compressor, gate) = (
                    times.compressor[times.compressor.count * 99 / 100], times.gate[times.gate.count * 99 / 100]
                )
                let khz = rate / 1_000
                for (name, sorted) in [("compressor", times.compressor), ("noise gate", times.gate)] {
                    let mean = sorted.reduce(.zero, +) / sorted.count
                    let p99 = sorted[sorted.count * 99 / 100]
                    print(
                        "bench report: \(input.rawValue) push at \(khz) kHz, \(name): mean \(mean), p99 \(p99), max \(sorted.last!)"
                    )
                }
                let added = (gate - compressor) / .microseconds(1)
                print(
                    "bench report: C2 e \(input.rawValue) push at \(khz) kHz: the noise gate adds \(added) us to the p99, bound 40 us"
                )
                Self.expectNoAllocation(mallocs, "the \(input.rawValue) push at \(khz) kHz")
                expectWithinBudget(
                    gate, compressor + .microseconds(40),
                    "C2 e: the \(input.rawValue) push p99 at \(khz) kHz is \(gate)")
            }
        }
        print("NoiseGateBenchmark push: CPU \(ListenPushBenchmark.cpu)")
    }

    private static func expectNoAllocation(_ mallocs: Int, _ name: String) {
        #if DEBUG
            if mallocs > 0 { print("bench report: C2 e: \(name): \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "C2 e: \(name): \(mallocs) allocations")
        #endif
    }

    /// The sorted times of `count` runs of `body` on each track, for the compressor alone and for
    /// the compressor with the noise gate in turn, and the allocations of the runs. Each track has
    /// `frames` frames of the input.
    private static func time(
        _ input: Input, rate: Int, count: Int, frames: Int,
        _ body: (
            inout CompressorDetector, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>,
            UnsafeMutablePointer<Float>
        ) -> Void
    ) throws -> (times: (compressor: [Duration], gate: [Duration]), mallocs: Int) {
        let curve = try TrackCompressor.Amount(100).curve
        let compressor = try #require(CompressorDetector.Parameters(curve: curve, noiseGate: nil, sampleRate: rate))
        let gate = try #require(CompressorDetector.Parameters(curve: curve, noiseGate: .standard, sampleRate: rate))
        let scratches = (0..<2 * tracks).map { _ in CompressorDetector.Scratch.allocate(sampleRate: rate) }
        var detectors = scratches.indices.map {
            CompressorDetector(parameters: $0 < tracks ? compressor : gate, scratch: scratches[$0])
        }
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 2 * tracks * frames)
        let gains = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer {
            for scratch in scratches { scratch.deallocate() }
            samples.deallocate()
            gains.deallocate()
        }
        for channel in 0..<2 * tracks {
            let signal = Self.signal(input, channel: channel, rate: rate, frames: frames)
            (samples + channel * frames).update(from: signal, count: frames)
        }
        var times = (
            compressor: [Duration](repeating: .zero, count: count), gate: [Duration](repeating: .zero, count: count)
        )
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        let state = MallocCount.state
        state.pointee = MallocState(thread: pthread_self(), count: 0)
        _ = MallocCount.allocate
        hook.pointee = MallocCount.logger
        allocateOnce()
        let control = state.pointee.count
        state.pointee.count = 0
        let clock = ContinuousClock()
        for run in 0..<count {
            for first in [0, tracks] {
                let start = clock.now
                for track in 0..<tracks {
                    let left = samples + 2 * track * frames
                    body(&detectors[first + track], left, left + frames, gains)
                }
                if first == 0 { times.compressor[run] = clock.now - start } else { times.gate[run] = clock.now - start }
            }
        }
        hook.pointee = before
        let mallocs = state.pointee.count
        #expect(control > 0, "the malloc count sees an allocation")
        times.compressor.sort()
        times.gate.sort()
        return (times, mallocs)
    }

    /// Loud: a sine of amplitude 0.5 at a frequency for each channel. Zone: uniform noise at -58
    /// dBFS RMS, under the threshold, so the noise gate logs each grid frame and the compressor none.
    private static func signal(_ input: Input, channel: Int, rate: Int, frames: Int) -> [Float] {
        switch input {
        case .loud:
            let hertz = Double(200 + 37 * (channel / 2) + 11 * (channel % 2))
            return (0..<frames).map { Float(0.5 * sin(2 * Double.pi * hertz * Double($0) / Double(rate))) }
        case .zone:
            var random = SeededGenerator(seed: UInt64(channel + 1))
            // Uniform noise of peak p has an RMS of p / sqrt(3).
            let peak = Float(pow(10, -58.0 / 20) * 3.0.squareRoot())
            return (0..<frames).map { _ in Float.random(in: -peak...peak, using: &random) }
        }
    }
}
