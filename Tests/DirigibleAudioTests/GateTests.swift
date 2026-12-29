import Foundation
import Testing
import os

/// The guard of `Gate.waitOnce`: a wait on a thread of the concurrency pool is an issue, and a
/// wait on another thread holds until `open`. The `entered` cases bind the hang bound of the wait.
/// The `until` cases hold the main actor, so they run one at a time: a hold of one case moves the
/// wait of the other.
@Suite(.serialized)
struct GateTests {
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

    /// After the first missed wait of a test, its next waits have 60 s at most. A shorter bound stays.
    @Test func aMissedWaitShortensTheNextWaitsOfItsTest() {
        func bound(_ limit: Duration) -> Duration {
            WaitSettings.$bound.withValue(limit) { BoundedWait("until", "the next wait").bound }
        }
        #expect(bound(.seconds(600)) == .seconds(600), "no wait missed")

        withKnownIssue { BoundedWait("until", "the missed wait").fail() }

        #expect(bound(.seconds(600)) == .seconds(60))
        #expect(bound(.seconds(2)) == .seconds(2))
    }

    private nonisolated static func hold(_ gate: Gate) { gate.waitOnce() }
}
