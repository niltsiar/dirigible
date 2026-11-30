import Foundation
import Testing

/// The gates of Support+Fakes.swift. The `DirigibleAudioTests` copies have the same cases.
struct GateTests {
    /// A wait on a thread of the concurrency pool is an issue. The gate is open before the wait, so
    /// a missing guard ends the wait with no issue, and the test fails: it does not hang.
    @Test func aGateOnAPoolThreadIsAnIssue() async {
        let gate = Gate()
        gate.open()
        await withKnownIssue {
            await Self.holdOnThePool(gate)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("pool") }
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

    @concurrent private nonisolated static func holdOnThePool(_ gate: Gate) async { hold(gate) }

    private nonisolated static func hold(_ gate: Gate) { gate.waitOnce() }
}
