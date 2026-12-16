import Foundation
import Testing

@testable import DirigibleAudio

/// C2 e of run live-deess, in an optimized build (`scripts/bench.sh DeEssDetectorBenchmark`): the
/// split and the detector of 8 stereo tracks at 48 kHz, 2,000 Hz, and a largest cut of 40 dB, in
/// pieces of `ListenEQ.chunkLimit` frames. A Player chunk of 1x with the M + G lead (10,720 frames):
/// p95 2.7 ms or less. A push of 512 frames: p99 0.17 ms or less (the p50 is only printed). Both
/// with no allocation. A debug build only prints the times and the allocation count.
struct DeEssDetectorBenchmark {
    static let chunkBudget: Duration = .microseconds(2700)
    static let pushBudget: Duration = .microseconds(170)
    static let (rate, tracks, piece) = (48_000, 8, ListenEQ.chunkLimit)
    #if DEBUG
        static let (chunks, pushes) = (5, 100)
    #else
        static let (chunks, pushes) = (200, 10_000)
    #endif

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aChunkWithTheLeadFitsTheStageBudget() throws {
        let (lead, chunk) = (CompressorDetector.memory(sampleRate: Self.rate), Self.rate / 10 + 1)
        #expect(lead + chunk == 10_720)
        let (times, mallocs) = try Self.time(count: Self.chunks, frames: lead + chunk) { detector, left, right, gains in
            detector.reset(phase: 0)
            var done = 0
            while done < lead + chunk {
                let count = min(Self.piece, lead + chunk - done)
                detector.run(left + done, right + done, count: count, gains: done < lead ? nil : gains)
                done += count
            }
        }
        let (p50, p95) = (times[times.count / 2], times[times.count * 95 / 100])
        print("bench report: de-ess of 8 stereo tracks, 10,720 frames: p50 \(p50), p95 \(p95)")
        print("DeEssDetectorBenchmark chunk: mallocs \(mallocs), CPU \(ListenPushBenchmark.cpu)")
        Self.expectNoAllocation(mallocs, "the chunk")
        expectWithinBudget(p95, Self.chunkBudget, "C2 e: the chunk p95 is \(p95)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aPushFitsTheMonitorBudget() throws {
        let (times, mallocs) = try Self.time(count: Self.pushes, frames: Self.piece) { detector, left, right, gains in
            detector.run(left, right, count: Self.piece, gains: gains)
        }
        let (p50, p99) = (times[times.count / 2], times[times.count * 99 / 100])
        let mean = times.reduce(.zero, +) / times.count
        print("bench report: de-ess of 8 stereo tracks, 512 frames: mean \(mean), p99 \(p99), max \(times.last!)")
        let microseconds = p50 / .microseconds(1)
        print("DeEssDetectorBenchmark push: p50 \(microseconds) us, mallocs \(mallocs), CPU \(ListenPushBenchmark.cpu)")
        Self.expectNoAllocation(mallocs, "the push")
        expectWithinBudget(p99, Self.pushBudget, "C2 e: the push p99 is \(p99)")
    }

    private static func expectNoAllocation(_ mallocs: Int, _ name: String) {
        #if DEBUG
            if mallocs > 0 { print("bench report: C2 e: \(name): \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "C2 e: \(name): \(mallocs) allocations")
        #endif
    }

    /// The sorted times of `count` runs of `body` on each track, on the next `frames` frames of a
    /// voice-like signal, and the allocations of the runs.
    private static func time(
        count: Int, frames: Int,
        _ body: (
            inout DeEssDetector, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>
        ) ->
            Void
    ) throws -> (times: [Duration], mallocs: Int) {
        let parameters = try #require(DeEssDetector.Parameters(hertz: 2_000, decibels: 40, sampleRate: rate))
        let source = Self.signal(frames: 2 * rate)
        let scratches = (0..<tracks).map { _ in DeEssDetector.Scratch.allocate(sampleRate: rate) }
        var detectors = scratches.map { DeEssDetector(parameters: parameters, scratch: $0) }
        let work = UnsafeMutablePointer<Float>.allocate(capacity: 2 * tracks * frames)
        let gains = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        var times = [Duration](repeating: .zero, count: count)
        defer {
            for scratch in scratches { scratch.deallocate() }
            work.deallocate()
            gains.deallocate()
        }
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
        var position = 0
        source.withUnsafeBufferPointer { source in
            for run in 0..<count {
                if position + frames > rate * 2 { position = 0 }
                for channel in 0..<2 * tracks {
                    (work + channel * frames).update(from: source.baseAddress! + position, count: frames)
                }
                let start = clock.now
                for track in 0..<tracks {
                    body(&detectors[track], work + 2 * track * frames, work + (2 * track + 1) * frames, gains)
                }
                times[run] = clock.now - start
                position += frames
            }
        }
        hook.pointee = before
        let mallocs = state.pointee.count
        #expect(control > 0, "the malloc count sees an allocation")
        times.sort()
        return (times, mallocs)
    }

    /// A 200 Hz vowel at -20 dBFS with an 8 kHz tone at -10 dBFS in each other 100 ms.
    private static func signal(frames: Int) -> [Float] {
        (0..<frames).map { index in
            let time = Double(index) / Double(rate)
            let high = (index / (rate / 10)) % 2 == 1 ? 0.3 * sin(2 * Double.pi * 8_000 * time) : 0
            return Float(0.1 * sin(2 * Double.pi * 200 * time) + high)
        }
    }
}
