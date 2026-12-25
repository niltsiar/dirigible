import DirigibleCore
import Testing

@testable import DirigibleAudio

/// C14 a of run track-eq (decision 0083 D7): an EQ drag step plays in the Player and the record
/// monitor with no edit and no save, `endPreview` plays the session EQ again, and a take refuses the
/// preview and the EQ edit, as it refuses a match. Fixture: the monitor of `StudioListenMixTests`
/// (`t1` on `duo` channel 1). A cookbook peak plays its gain at its center: +3.0 dB at 5 kHz.
@MainActor
struct StudioEQPreviewTests {
    let mix = StudioListenMixTests()
    static let peak = Spec(mid: (5_000, 30, 300))
    let effect = StudioListenMixTests.PreviewedEffect<TrackEQ>(
        off: .flat, value: \.eq, preview: { studio, eq, track in try studio.previewEQ(eq, track: track) },
        edit: { session, eq throws(SessionError) in try session.setEQ(["t1": eq]) })

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        try await mix.expectAPreviewWithNoEditAndNoSave(effect, Self.peak.eq()) { monitor, feed, plays, message in
            await mix.untilTone(monitor, feed, plays ? 3.0 : 0, within: 0.01, message)
        }
    }

    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        try await mix.expectATakeRefusesThePreviewAndTheEdit(effect, Self.peak.eq())
    }
}
