import CMainStack
import Foundation
import Testing
import os

/// One walk and its suspend window in `mach_absolute_time` ticks.
typealias WalkWindow = (status: kern_return_t, start: UInt64, end: UInt64)

func walkWindow(_ thread: ms_thread, pause: Bool) -> WalkWindow {
    var frames = [UInt](repeating: 0, count: 128)
    let result = ms_walk(thread, &frames, Int32(frames.count))
    if pause { usleep(1000) }
    return (result.status, result.suspended_at, result.resumed_at)
}

/// True when an ascending list of stamps has one between `start` and `end`.
func holdsStamp<Stamps: RandomAccessCollection<UInt64>>(_ stamps: Stamps, after start: UInt64, before end: UInt64)
    -> Bool where Stamps.Index == Int
{
    var low = 0
    var high = stamps.count
    while low < high {
        let middle = (low + high) / 2
        if stamps[middle] <= start { low = middle + 1 } else { high = middle }
    }
    return low < stamps.count && stamps[low] < end
}

/// Runs `body` on a new thread of `qos` and returns its result, or nil at the hang bound.
func onThread<T: Sendable>(_ qos: QualityOfService, _ body: @escaping @Sendable () -> T) async -> T? {
    let result = OSAllocatedUnfairLock<T?>(initialState: nil)
    let thread = Thread {
        let value = body()
        result.withLock { $0 = value }
    }
    thread.qualityOfService = qos
    thread.start()
    var wait = BoundedWait("onThread", "the thread ends")
    defer { wait.end() }
    while !wait.isPastBound {
        if let value = result.withLock({ $0 }) { return value }
        wait.report()
        try? await Task.sleep(for: .milliseconds(5))
    }
    wait.fail()
    return nil
}

/// A user-interactive thread that stores `mach_absolute_time` each 2 us or more in a
/// preallocated array while `stamps(true)` holds, until `stop`. The stamps under `count` do not
/// change. With no stamps, it sleeps, so it adds no load.
final class Bystander: @unchecked Sendable {
    static let capacity = 1 << 21
    private let stamps = UnsafeMutablePointer<UInt64>.allocate(capacity: capacity)
    private let state = OSAllocatedUnfairLock(
        initialState: (thread: ms_thread?.none, stamps: false, stop: false, count: 0, done: false))

    /// Starts the thread and returns it, or nil at the hang bound.
    func started() async -> ms_thread? {
        let thread = Thread { self.run() }
        thread.qualityOfService = .userInteractive
        thread.start()
        var wait = BoundedWait("Bystander.started", "the bystander starts")
        defer { wait.end() }
        while !wait.isPastBound {
            if let thread = state.withLock({ $0.thread }) { return thread }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
        wait.fail()
        return nil
    }

    func stop() { state.withLock { $0.stop = true } }

    var isStopped: Bool { state.withLock { $0.stop } }

    /// True when the buffer holds `capacity` stamps: no later window can hold one.
    var isFull: Bool { state.withLock { $0.count >= Self.capacity } }

    func stamps(_ on: Bool) { state.withLock { $0.stamps = on } }

    /// Stops the thread and returns its stamps, or nil at the hang bound.
    func stopped() async -> [UInt64]? {
        stop()
        var wait = BoundedWait("Bystander.stopped", "the bystander stops")
        defer { wait.end() }
        while !wait.isPastBound {
            if let count = state.withLock({ $0.done ? $0.count : nil }) {
                defer { stamps.deallocate() }
                return Array(UnsafeBufferPointer(start: stamps, count: count))
            }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
        wait.fail()
        return nil
    }

    private func run() {
        state.withLock { $0.thread = ms_thread_current() }
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        let gap = 2_000 * UInt64(timebase.denom) / UInt64(timebase.numer)
        var count = 0
        var last: UInt64 = 0
        var stamping = false
        while true {
            let now = mach_absolute_time()
            if stamping, now - last >= gap, count < Self.capacity {
                stamps[count] = now
                count += 1
                last = now
            }
            let total = count
            let (stop, on) = state.withLock { state in
                state.count = total
                return (state.stop, state.stamps)
            }
            if stop { break }
            if !on { usleep(100) }
            stamping = on
        }
        state.withLock { $0.done = true }
    }

    /// True when a stamp so far lies inside the window.
    func hasStamp(inside window: WalkWindow) -> Bool {
        let count = state.withLock { $0.count }
        return holdsStamp(UnsafeBufferPointer(start: stamps, count: count), after: window.start, before: window.end)
    }
}
