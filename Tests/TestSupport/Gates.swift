import DirigibleCore
import Foundation
import Testing

/// Holds the first caller of `wait` until `open`, with no limit: the test opens it in a `defer`.
/// It polls, so it blocks no thread of the concurrency pool. Later callers pass.
public final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    private var inside = false
    private var opened = false

    public init() {}

    public func wait() async {
        guard
            lock.withLock({ () -> Bool in
                defer { used = true }
                if !used { inside = true }
                return !used
            })
        else { return }
        let start = ContinuousClock.now
        defer { reportWait("AsyncGate.wait", since: start, "AsyncGate") }
        while !lock.withLock({ opened }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    public func open() { lock.withLock { opened = true } }

    /// Returns when the first caller is inside `wait`. At the hang bound, it records a failure.
    public func entered(sourceLocation: SourceLocation = #_sourceLocation) async {
        var wait = BoundedWait(
            "AsyncGate.entered", "No block entered the gate", sourceLocation: sourceLocation)
        defer { wait.end() }
        while !lock.withLock({ inside }) {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Holds one caller of `waitOnce` until `open`, with no limit: the first one, or with `at` the
/// caller of that number (1-based). The other callers pass. The test opens it in a `defer`
/// (waits-and-limits.md), because a hold of product work has no limit.
/// A test holds a write with it and waits with `entered` until the write is inside the gate.
public final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private let heldCall: Int
    private var calls = 0

    public init(at call: Int = 1) { heldCall = call }

    /// True from the time that the held caller is inside `waitOnce`, also after `open`.
    public var isHeld: Bool { lock.withLock { calls >= heldCall } }

    /// A call with a false `condition` passes and does not count.
    @available(*, noasync, message: "It blocks a thread of the concurrency pool. Use AsyncGate in async code.")
    public func waitOnce(when condition: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) {
        guard condition,
            lock.withLock({ () -> Bool in
                calls += 1
                return calls == heldCall
            })
        else { return }
        // `noasync` refuses this call in async code, but not in a synchronous hook that a
        // `@concurrent` function calls. The label of the current queue names the pool, so such a
        // call is an issue, and it returns at once.
        guard !String(cString: __dispatch_queue_get_label(nil)).hasSuffix(".cooperative") else {
            Issue.record("Gate.waitOnce blocks a thread of the concurrency pool", sourceLocation: sourceLocation)
            return
        }
        let start = ContinuousClock.now
        defer { reportWait("Gate.waitOnce", since: start, "Gate") }
        semaphore.wait()
    }

    /// A second `open` leaves the semaphore at 1, which no later caller reads.
    public func open() { semaphore.signal() }

    /// Returns when the held caller is inside `waitOnce`. At the hang bound, it records a failure.
    public func entered(sourceLocation: SourceLocation = #_sourceLocation) async {
        var wait = BoundedWait("Gate.entered", "No write entered the gate", sourceLocation: sourceLocation)
        defer { wait.end() }
        while !isHeld {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Holds each caller of `wait` until `open`, with no limit: the test opens it in a `defer`. Once
/// open, every caller, now or later, passes. A caller suspends on a continuation, so the gate
/// has no poll and no wall-clock wait, and blocks no thread.
public final class EventGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// True while a caller waits.
    public var waiting: Bool { lock.withLock { !waiters.isEmpty } }

    public func wait() async {
        await withCheckedContinuation { continuation in
            let pass = lock.withLock { () -> Bool in
                if !opened { waiters.append(continuation) }
                return opened
            }
            if pass { continuation.resume() }
        }
    }

    public func open() {
        let released = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            opened = true
            defer { waiters = [] }
            return waiters
        }
        for waiter in released { waiter.resume() }
    }
}
