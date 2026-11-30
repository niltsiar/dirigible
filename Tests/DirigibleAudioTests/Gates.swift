import Foundation
import Testing

/// Holds the first caller of `wait` until `open`, with no limit: the test opens it in a `defer`.
/// It polls, so it blocks no thread of the concurrency pool. Later callers pass.
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    private var inside = false
    private var opened = false

    func wait() async {
        guard
            lock.withLock({ () -> Bool in
                defer { used = true }
                inside = !used
                return !used
            })
        else { return }
        let start = ContinuousClock.now
        defer { reportWait("AsyncGate.wait", since: start, "AsyncGate") }
        while !lock.withLock({ opened }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func open() { lock.withLock { opened = true } }

    /// Returns when the first caller is inside `wait`. At the hang bound, it records a failure.
    func entered() async {
        var wait = BoundedWait("AsyncGate.entered", "No block entered the gate")
        defer { wait.end() }
        while !lock.withLock({ inside }) {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Holds the first caller of `waitOnce` until `open`, with no limit; later callers pass. The test
/// opens it in a `defer` (waits-and-limits.md), because a hold of product work has no limit.
/// A test holds a write with it and waits with `entered` until the write is inside the gate.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var used = false
    private var inside = false

    @available(*, noasync, message: "It blocks a thread of the concurrency pool. Use AsyncGate in async code.")
    func waitOnce() {
        guard
            lock.withLock({ () -> Bool in
                defer { used = true }
                return !used
            })
        else { return }
        lock.withLock { inside = true }
        // `noasync` refuses this call in async code, but not in a synchronous hook that a
        // `@concurrent` function calls. The label of the current queue names the pool (probe P1 of
        // run test-pool-health), so such a call is an issue, and it returns at once.
        guard !String(cString: __dispatch_queue_get_label(nil)).hasSuffix(".cooperative") else {
            Issue.record("Gate.waitOnce blocks a thread of the concurrency pool")
            return
        }
        let start = ContinuousClock.now
        defer { reportWait("Gate.waitOnce", since: start, "Gate") }
        semaphore.wait()
    }

    func open() { semaphore.signal() }

    /// Returns when the first caller is inside `waitOnce`. At the hang bound, it records a failure.
    func entered() async {
        var wait = BoundedWait("Gate.entered", "No write entered the gate")
        defer { wait.end() }
        while !lock.withLock({ inside }) {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Counts the calls of a test step and throws on the calls that `fails` names (1-based).
final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let fails: @Sendable (Int) -> Bool

    init(fails: @escaping @Sendable (Int) -> Bool = { _ in false }) { self.fails = fails }

    var calls: Int { lock.withLock { count } }

    /// Adds one call. True when this call must fail.
    func next() -> Bool {
        fails(
            lock.withLock { () -> Int in
                count += 1
                return count
            })
    }
}
