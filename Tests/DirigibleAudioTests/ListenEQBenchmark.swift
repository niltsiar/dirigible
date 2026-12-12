import Accelerate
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
            "bench report: one cascade design at 48 kHz: p50 \(Self.seconds(p50)) seconds, "
                + "p95 \(Self.seconds(p95)) seconds")
        expectWithinBudget(p95, Self.designBudget, "C20 a: the design p95 is \(p95)")
    }

    /// 8 stereo tracks of p7-older at amount 100 (25 sections) on one 512-frame chunk:
    /// p99 0.8 ms or less over 10,000 chunks, with no allocation. The same 16 channels through
    /// `vDSP_biquadD` are timed with no gate, for the cost Reverse of the plan.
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
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        let clock = ContinuousClock()
        let (control, mallocs) = cascade.coefficients.withUnsafeBufferPointer { coefficients in
            let coefficients = coefficients.baseAddress!
            // Each value of the hook is set before the hook, so the hook starts no lazy global.
            let count = MallocCount.state
            count.pointee = MallocState(thread: pthread_self(), count: 0)
            _ = MallocCount.allocate
            hook.pointee = MallocCount.logger
            allocateOnce()
            let control = count.pointee.count
            allocateOnFreshThread()
            count.pointee.count = 0
            for chunk in 0..<Self.chunks {
                scratch.update(from: source, count: channels * frames)
                let start = clock.now
                for track in 0..<channels / 2 {
                    ListenEQ.run(
                        coefficients, mask: (1 << 25) - 1, state: state + track * ListenEQ.stateCount,
                        left: scratch + 2 * track * frames, right: scratch + (2 * track + 1) * frames, frames: frames)
                }
                times[chunk] = clock.now - start
            }
            hook.pointee = before
            return (control, count.pointee.count)
        }
        let (mean, p99, last) = Self.statistics(times)
        print(
            "bench report: cascade of 16 channels, 512 frames: mean \(Self.seconds(mean)) seconds, "
                + "p99 \(Self.seconds(p99)) seconds, max \(Self.seconds(last)) seconds")
        try timeBiquad(cascade, source: source, channels: channels, frames: frames)
        print("ListenEQBenchmark: mallocs \(mallocs), CPU \(ListenPushBenchmark.cpu)")
        #expect(control > 0, "the malloc count sees an allocation")
        #if DEBUG
            if mallocs > 0 { print("bench report: C20: \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "C20: \(mallocs) allocations around \(Self.chunks) chunks")
        #endif
        expectWithinBudget(p99, Self.cascadeGate, "L2-S1 gate: the cascade p99 is \(p99)")
    }

    /// The same channels and chunks through one `vDSP_biquadD` setup, one delay array per channel.
    private func timeBiquad(
        _ cascade: MatchCascade, source: UnsafePointer<Double>, channels: Int, frames: Int
    ) throws {
        let sections = cascade.sectionCount
        let setup = try #require(
            cascade.coefficients.withUnsafeBufferPointer {
                vDSP_biquad_CreateSetupD($0.baseAddress!, vDSP_Length(sections))
            })
        let delays = UnsafeMutablePointer<Double>.allocate(capacity: channels * (2 * sections + 2))
        let output = UnsafeMutablePointer<Double>.allocate(capacity: channels * frames)
        let times = UnsafeMutableBufferPointer<Duration>.allocate(capacity: Self.chunks)
        defer {
            vDSP_biquad_DestroySetupD(setup)
            delays.deallocate()
            output.deallocate()
            times.deallocate()
        }
        delays.initialize(repeating: 0, count: channels * (2 * sections + 2))
        let clock = ContinuousClock()
        for chunk in 0..<Self.chunks {
            let start = clock.now
            for channel in 0..<channels {
                vDSP_biquadD(
                    setup, delays + channel * (2 * sections + 2), source + channel * frames, 1,
                    output + channel * frames, 1, vDSP_Length(frames))
            }
            times[chunk] = clock.now - start
        }
        let (mean, p99, last) = Self.statistics(times)
        print(
            "bench report: vDSP_biquadD of 16 channels, 512 frames: mean \(Self.seconds(mean)) seconds, "
                + "p99 \(Self.seconds(p99)) seconds, max \(Self.seconds(last)) seconds")
    }

    private static func statistics(_ times: UnsafeMutableBufferPointer<Duration>)
        -> (mean: Duration, p99: Duration, max: Duration)
    {
        var sorted = times
        sorted.sort()
        return (sorted.reduce(.zero, +) / sorted.count, sorted[sorted.count * 99 / 100], sorted[sorted.count - 1])
    }

    private static func seconds(_ time: Duration) -> Double {
        Double(time.components.seconds) + Double(time.components.attoseconds) * 1e-18
    }
}
