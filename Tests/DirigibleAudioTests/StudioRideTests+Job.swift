import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The job rules of Level Over Time: fixture A with a passage at -10 dB.
@MainActor
struct StudioRideJobTests {
    static let speech = rideSpeech(seconds: 40) { (12..<28).contains($0) ? -10 : 0 }

    /// A ride holds the `.riding` transport and refuses an edit; then it is one undo entry:
    /// Undo gives the clip with no ride and Redo the ride, with no read.
    @Test func rideIsOneUndoEntry() async throws {
        let fixture = try await RideFixture(Self.speech)
        let gate = AsyncGate()
        defer { gate.open() }
        fixture.studio.environment.beforeFinalize = { await gate.wait() }
        let riding = Task { try await fixture.ride() }
        await gate.entered()
        #expect(throws: StudioError.busy) { try fixture.studio.edit(ripple: false) { _ throws(SessionError) in } }
        gate.open()
        _ = try await riding.value
        let ridden = try fixture.clip().ride
        #expect(!ridden.isEmpty && fixture.studio.transport == .idle)
        try fixture.studio.undo()
        let undone = try fixture.clip().ride
        #expect(undone.isEmpty && !fixture.studio.canUndo, "the ride is more than one entry")
        try fixture.studio.redo()
        #expect(try fixture.clip().ride == ridden, "Redo did not give the ride")
    }
}
