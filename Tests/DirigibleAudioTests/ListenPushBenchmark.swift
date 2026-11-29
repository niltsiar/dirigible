import CoreAudio
import Darwin
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The `malloc_logger` hook of libmalloc: libmalloc calls it after each allocation and free.
private typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

/// The allocations on the thread of `MallocCount.thread` while the hook is set. Only the hook and
/// the bench thread use these values, and the bench sets the thread before it sets the hook.
private enum MallocCount {
    nonisolated(unsafe) static var thread: pthread_t?
    nonisolated(unsafe) static var count = 0
    /// The type bit of an allocation (`MALLOC_LOG_TYPE_ALLOCATE`).
    static let allocate: UInt32 = 2

    static let logger: MallocLogger = { type, _, _, _, _, _ in
        guard type & MallocCount.allocate != 0, let thread = MallocCount.thread,
            pthread_equal(pthread_self(), thread) != 0
        else { return }
        MallocCount.count += 1
    }

    /// The hook variable of libmalloc.
    static var hook: UnsafeMutablePointer<MallocLogger?>? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")?.assumingMemoryBound(to: MallocLogger?.self)
    }
}

/// An allocation that the optimizer cannot remove.
@inline(never) private func allocateOnce() {
    let bytes = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
    bytes.storeBytes(of: 1, as: Int.self)
    bytes.deallocate()
}

/// C9 of run record-monitor-fader: the listen push of one 512-frame block with 8 stereo tracks on
/// one device takes 1 ms or less at p99 over 10,000 blocks, and allocates nothing, in an
/// optimized build (`make bench FILTER=ListenPushBenchmark`). Each 16th block changes the gains,
/// so a ramp runs. A debug build only prints the times and the allocation count.
struct ListenPushBenchmark {
    static let budget: Duration = .milliseconds(1)
    static let blocks = 10_000

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightStereoTracksFitTheBudget() throws {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        ring.storeSpeakers(false, ticket: 1)
        let mix = { (gain: Float) in
            (0..<8).map {
                ListenTrack(id: TrackID("t\($0 + 1)"), channels: .stereo(2 * $0 + 1, 2 * $0 + 2), gain: gain)
            }
        }
        ring.setMix(mix(0.5))
        let signal = DeviceSignal.sines(seconds: 512.0 / 48_000, layout: [16])
        let times = UnsafeMutableBufferPointer<Duration>.allocate(capacity: Self.blocks)
        defer { times.deallocate() }
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer {
            left.deallocate()
            right.deallocate()
        }
        let clock = ContinuousClock()
        let (control, mallocs) = withPaddedList(signal, 0..<512) { list in
            // Each value of the hook is set before the hook, so the hook starts no lazy global.
            MallocCount.thread = pthread_self()
            MallocCount.count = 0
            hook.pointee = MallocCount.logger
            allocateOnce()
            let control = MallocCount.count
            MallocCount.count = 0
            for block in 0..<Self.blocks {
                if block % 16 == 0 {
                    hook.pointee = before
                    ring.setMix(mix(block % 32 == 0 ? 0.25 : 0.5))
                    hook.pointee = MallocCount.logger
                }
                let start = clock.now
                ring.push(list)
                times[block] = clock.now - start
                ring.pull(frames: 512, left: left, right: right)
            }
            hook.pointee = before
            return (control, MallocCount.count)
        }
        let sorted = times.sorted()
        let (p50, p99) = (sorted[Self.blocks / 2], sorted[Self.blocks * 99 / 100])
        let mean = sorted.reduce(.zero, +) / Self.blocks
        let seconds = { (time: Duration) in
            Double(time.components.seconds) + Double(time.components.attoseconds) * 1e-18
        }
        print(
            "bench report: push of 512 frames with 8 stereo tracks: mean \(seconds(mean)) seconds, "
                + "p99 \(seconds(p99)) seconds, max \(seconds(sorted[Self.blocks - 1])) seconds")
        print("ListenPushBenchmark: p50 \(seconds(p50) * 1e6) us, mallocs \(mallocs), CPU \(Self.cpu)")
        #expect(control > 0, "the malloc count sees an allocation")
        #if DEBUG
            if mallocs > 0 { print("bench report: C9: \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "C9: \(mallocs) allocations around \(Self.blocks) pushes")
        #endif
        #expect(ring.droppedPushes == 0, "each push reached the ring")
        expectWithinBudget(p99, Self.budget, "C9: the push p99 is \(p99)")
    }

    static var cpu: String {
        var size = 0
        _ = sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        _ = sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return String(cString: &name)
    }
}
