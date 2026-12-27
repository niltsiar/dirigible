import DirigibleCore
import Testing

@testable import DirigibleAudio

/// The close of the window while a stop runs (decision 0070, **Stop**), on the package and the
/// input of `StudioPreRollTests`.
@MainActor
struct StopSettleTests {
    /// The stop of a pre-roll take waits in its Player stop when the close comes. The close returns
    /// after the finalize of the take, so the next open has no pending take.
    @Test func aCloseWaitsForTheStopOfAPreRollTake() async throws {
        let fixture = try await StudioPreRollTests()
        let studio = try await fixture.studio()
        try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1)
        await fixture.input(from: -500_000_000, seconds: 1)
        // After the start, which also stops the Player.
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.beforePlayerStop = { await gate.wait() }
        let stop = Task { try await studio.stopRecording() }
        await until("the stop does not wait in the Player stop") { gate.waiting }

        let close = Task { () async -> (transport: Studio.Transport, pending: Recording?, clip: Clip?) in
            await studio.settle()
            return (studio.transport, studio.pendingTake, fixture.takeClip(studio))
        }
        await until("settle() does not wait for the stop") { studio.settling && studio.writesWaiting == 1 }
        gate.open()
        let closed = await close.value
        try await stop.value

        #expect(closed.transport == .idle, "\(closed.transport)")
        #expect(closed.pending == nil, "the take is pending after the close")
        #expect(closed.clip?.length == 24_000, "\(String(describing: closed.clip))")
    }
}
