import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C20 a of run record-monitor-fader, slice L2-S1, in an optimized build
/// (`scripts/bench.sh ListenEQBenchmark`): one match cascade design, and the cascade of 16
/// channels before the push runs it. A debug build only prints the times and the allocation count.
struct ListenEQBenchmark {
    /// No more than the 0074 kernel design of an Amount drag step (decision 0074 D2).
    static let designBudget: Duration = .microseconds(1300)
    /// The gate of the cascade loop before the push runs it, under the push budget of 1 ms p99.
    static let cascadeGate: Duration = .microseconds(800)
    #if DEBUG
        static let chunks = 100
    #else
        static let chunks = 10_000
    #endif

    /// One design at 48 kHz for each amount of p7-older, three times over: p95 1.3 ms or less.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aDesignFitsTheDragStepBudget() throws {
        let gains = try (1...100).map { try MatchCorpus.gains(MatchCorpus.p7Older, amount: $0) }
        var times: [Duration] = []
        times.reserveCapacity(3 * gains.count)
        var sections = 0
        let clock = ContinuousClock()
        for _ in 0..<3 {
            for band in gains {
                let start = clock.now
                let cascade = MatchCascade(gains: band, sampleRate: 48_000)
                times.append(clock.now - start)
                sections += cascade.sectionCount
            }
        }
        #expect(sections == 3 * gains.count * ThirdOctave.bandCount, "each design has 25 sections")
        times.sort()
        let (p50, p95) = (times[times.count / 2], times[times.count * 95 / 100])
        print(
            "bench report: one cascade design at 48 kHz: p50 \(p50 / .seconds(1)) seconds, "
                + "p95 \(p95 / .seconds(1)) seconds")
        expectWithinBudget(p95, Self.designBudget, "C20 a: the design p95 is \(p95)")
    }

    /// 8 stereo tracks of p7-older at amount 100 (25 sections) on one 512-frame chunk:
    /// p99 0.8 ms or less over 10,000 chunks, with no allocation.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func sixteenChannelCascadesFitTheGate() throws {
        let rate = 48_000.0
        let cascade = MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 100), sampleRate: rate)
        #expect(cascade.sectionCount == 25)
        let (channels, frames) = (16, 512)
        let source = UnsafeMutablePointer<Double>.allocate(capacity: channels * frames)
        let scratch = UnsafeMutablePointer<Double>.allocate(capacity: channels * frames)
        let state = UnsafeMutablePointer<Double>.allocate(capacity: channels / 2 * ListenEQ.stateCount)
        let times = UnsafeMutableBufferPointer<Duration>.allocate(capacity: Self.chunks)
        defer {
            source.deallocate()
            scratch.deallocate()
            state.deallocate()
            times.deallocate()
        }
        for channel in 0..<channels {
            let frequency = 110 * pow(2, Double(channel) / 3)
            for frame in 0..<frames {
                source[channel * frames + frame] = 0.25 * sin(2 * Double.pi * frequency * Double(frame) / rate)
            }
        }
        state.initialize(repeating: 0, count: channels / 2 * ListenEQ.stateCount)
        let clock = ContinuousClock()
        let mallocs = try cascade.coefficients.withUnsafeBufferPointer { coefficients in
            let coefficients = coefficients.baseAddress!
            return try MallocCount.count {
                for chunk in 0..<Self.chunks {
                    scratch.update(from: source, count: channels * frames)
                    let start = clock.now
                    for track in 0..<channels / 2 {
                        ListenEQ.run(
                            coefficients, mask: (1 << 25) - 1, state: state + track * ListenEQ.stateCount,
                            left: scratch + 2 * track * frames, right: scratch + (2 * track + 1) * frames,
                            frames: frames)
                    }
                    times[chunk] = clock.now - start
                }
            }
        }
        let (mean, p99, last) = Self.statistics(times)
        print(
            "bench report: cascade of 16 channels, 512 frames: mean \(mean / .seconds(1)) seconds, "
                + "p99 \(p99 / .seconds(1)) seconds, max \(last / .seconds(1)) seconds")
        print("ListenEQBenchmark: mallocs \(mallocs), CPU \(ListenPushBenchmark.cpu)")
        #if DEBUG
            if mallocs > 0 { print("bench report: C20: \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "C20: \(mallocs) allocations around \(Self.chunks) chunks")
        #endif
        expectWithinBudget(p99, Self.cascadeGate, "L2-S1 gate: the cascade p99 is \(p99)")
    }

    private static func statistics(_ times: UnsafeMutableBufferPointer<Duration>)
        -> (mean: Duration, p99: Duration, max: Duration)
    {
        var sorted = times
        sorted.sort()
        return (sorted.reduce(.zero, +) / sorted.count, sorted[sorted.count * 99 / 100], sorted[sorted.count - 1])
    }
}
