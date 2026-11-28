import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Code gate 1 of run record-monitor-fader: the fader gestures during a take.
extension TrackFaderTests {
    /// Item 2: during a take the double-click is one undo entry too.
    @Test func aDoubleClickDuringATakeMakesOneEdit() async throws {
        let (model, studio) = try await model()
        try setGain(studio, -6)
        let (window, view) = fader(model, studio)
        studio.transport = .recording(take: 1)

        try doubleClick(view, window, from: -6, jump: -36)

        #expect(studio.session.track("t1")?.gain == .zero, "C10: the double-click sets 0 dB during the take")
        studio.transport = .idle
        try studio.undo()
        #expect(studio.session.track("t1")?.gain.dB == -6, "C10: one undo gives the value before the double-click")
        window.close()
        await model.close()
    }
}
