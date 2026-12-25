import Foundation
import Testing
import os

/// The guard of `Gate.waitOnce`: a wait on a thread of the concurrency pool is an issue, and a
/// wait on another thread holds until `open`. The `entered` cases bind the hang bound of the wait.
/// The `until` cases hold the main actor, so they run one at a time: a hold of one case moves the
/// wait of the other.
@Suite(.serialized)
struct GateTests {
    @Test func aGateOnAPoolThreadIsAnIssue() async {
        let gate = Gate()
        defer { gate.open() }
        // Without the guard, the wait holds until this open.
        let opener = Task {
            try? await Task.sleep(for: .milliseconds(200))
            gate.open()
        }
        await withKnownIssue {
            await Self.holdOnThePool(gate)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("pool") }
        }
        await opener.value

        let offPool = Gate()
        defer { offPool.open() }
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .utility).async {
            offPool.waitOnce()
            done.withLock { $0 = true }
        }
        await offPool.entered()
        offPool.open()
        await until("the wait off the pool did not end") { done.withLock { $0 } }
    }

    /// A gate that no caller enters fails at the hang bound, with the text of the wait.
    @Test func aGateThatNoCallerEntersFailsAtTheHangBound() async {
        await WaitSettings.$bound.withValue(.seconds(1)) {
            await withKnownIssue {
                await Gate().entered()
            } matching: { issue in
                issue.description.contains("No write entered the gate (hang bound 1.0 seconds)")
            }
            await withKnownIssue {
                await AsyncGate().entered()
            } matching: { issue in
                issue.description.contains("No block entered the gate (hang bound 1.0 seconds)")
            }
        }
    }

    /// A later caller passes the gate and leaves the first caller inside: `entered` still returns.
    @Test func aSecondCallerLeavesTheAsyncGateEntered() async {
        let gate = AsyncGate()
        defer { gate.open() }
        let first = Task { await gate.wait() }
        await gate.entered()
        await gate.wait()

        await WaitSettings.$bound.withValue(.seconds(2)) { await gate.entered() }
        gate.open()
        await first.value
    }

    /// `open` ends each wait that is open at that time, and a wait after `open` returns at once.
    @Test func anEventGateReleasesEveryCaller() async {
        let gate = EventGate()
        let held = [Task { await gate.wait() }, Task { await gate.wait() }]
        gate.open()
        for task in held { await task.value }
        await gate.wait()
    }

    /// Control: a caller that enters before the bound ends the wait with no issue.
    @Test func aCallerThatEntersBeforeTheHangBoundEndsTheWait() async {
        let gate = Gate()
        let entered = Thread { gate.waitOnce() }
        defer { gate.open() }
        entered.start()
        await gate.entered()
    }

    /// The hang bound of `until` ends a wait that a hold moved: after a 3 s hold, a 1 s bound
    /// checks twice and records the issue. Without the bound, it polls for 1 s more. The count of
    /// checks does not change with the load, a wall time does.
    @Test @MainActor func aHoldPastTheCapEndsTheUntilWait() async {
        let ended = OSAllocatedUnfairLock(initialState: false)
        var held = false
        var checksAfterTheHold = 0
        await withKnownIssue {
            await WaitSettings.$bound.withValue(.seconds(1)) {
                await until("the condition is never true") {
                    if !held {
                        held = true
                        DispatchQueue.main.async {
                            Thread.sleep(forTimeInterval: 3)
                            ended.withLock { $0 = true }
                        }
                    }
                    if ended.withLock({ $0 }) { checksAfterTheHold += 1 }
                    return false
                }
            }
        }
        #expect(checksAfterTheHold <= 2, "checks after the hold: \(checksAfterTheHold)")
    }

    /// A stopwatch leaves a main-actor hold of other suites out of its elapsed time, so a
    /// wall-time assert does not fail on a hold (run flakes-2, S4).
    @Test @MainActor func aStopwatchLeavesAMainActorHoldOut() async {
        let watch = Stopwatch()
        DispatchQueue.main.async { Thread.sleep(forTimeInterval: 1.5) }
        try? await Task.sleep(for: .milliseconds(10))

        #expect(watch.wall >= .seconds(1.5))
        #expect(watch.elapsed < .seconds(1), "elapsed \(watch.elapsed)")
    }

    @concurrent private nonisolated static func holdOnThePool(_ gate: Gate) async { hold(gate) }

    private nonisolated static func hold(_ gate: Gate) { gate.waitOnce() }
}
