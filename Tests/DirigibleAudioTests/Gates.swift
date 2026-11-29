import Foundation
import Testing

/// Holds the first caller of `wait` until `open`, with a limit. It polls, so it blocks no thread
/// of the concurrency pool. Later callers pass.
final class AsyncGate: @unchecked Sendable {
    /// The limit of `wait`: 3 times the worst wait, 28.7 s (run test-pool-health,
    /// loops/s3loadb-5.log). The two copies print the same wait text.
    static let openLimit = Duration.seconds(87)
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
        let end = start + Self.openLimit
        while !lock.withLock({ opened }) {
            guard ContinuousClock.now < end else {
                Issue.record("The gate was not opened in \(Self.openLimit)")
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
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

/// Holds the first caller of `waitOnce` until `open`, with a limit; later callers pass.
/// A test holds a write with it and waits with `entered` until the write is inside the gate.
/// The autosave starts on the main actor, and in a full suite the `@MainActor` suites hold it
/// for many seconds (their inits write packages with `F_FULLFSYNC`). The limit of `waitOnce` is 3
/// times the worst wait, 21.8 s (run test-pool-health, loops/base-1.log).
final class Gate: @unchecked Sendable {
    /// The limit of `waitOnce` for a hold that no `defer` opens.
    static let openLimit = Duration.seconds(66)
    /// The limit of `waitOnce`. Nil: no limit, for a hold that must last until the test opens
    /// it in a `defer` (waits-and-limits.md). A hold with a limit ends when the test is slow.
    private let limit: Duration?
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var used = false
    private var inside = false
    /// The miss of a hold that timed out. The thread of the hold has no test, so `open()` records it.
    private var miss: String?

    /// No default, so each hold chooses nil or a limit.
    init(limit: Duration?) { self.limit = limit }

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
        guard let limit else { return semaphore.wait() }
        if semaphore.wait(timeout: .now() + limit / .seconds(1)) == .timedOut {
            let text = "The gate was not opened in \(limit)"
            lock.withLock { miss = text }
            FileHandle.standardError.write(Data("\(text)\n".utf8))
        }
    }

    func open() {
        semaphore.signal()
        let text = lock.withLock { () -> String? in
            defer { miss = nil }
            return miss
        }
        if let text { Issue.record(Comment(rawValue: text)) }
    }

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
