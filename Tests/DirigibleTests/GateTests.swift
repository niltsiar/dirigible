import Foundation
import Testing

/// The gates of Support+Fakes.swift. The `DirigibleAudioTests` copies have the same cases.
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
}
