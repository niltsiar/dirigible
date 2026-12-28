import DirigibleCore
import Testing

@testable import DirigibleAudio

/// C12 of run track-gate (decision 0088 D9): a slider drag step plays in the Player and the record
/// monitor with no edit and no save, `endPreview` plays the session noise gate again, and a take
/// refuses the preview and the noise gate edit, as it refuses a compressor. Fixture: the monitor of
/// `StudioListenMixTests` (`t1` on `duo` channel 1). `ToneFeed` plays over -20 dBFS, so the
/// standard noise gate cuts 0 dB: the monitor reads a cut of 0 while it plays a noise gate, and no
/// value while it plays none.
@MainActor
struct StudioNoiseGatePreviewTests {
    let mix = StudioListenMixTests()
    let effect = StudioListenMixTests.PreviewedEffect<TrackNoiseGate>(
        off: .off, value: \.noiseGate,
        preview: { studio, gate, track in try studio.preview(.noiseGate(gate), track: track) },
        edit: { session, gate throws(SessionError) in try session.setNoiseGate(["t1": gate]) })

    /// The noise gate cut of `t1` that the record monitor reads, also during play: nil when the
    /// monitor plays no noise gate.
    func monitorCut(_ studio: Studio) -> Float? {
        studio.listeners.values.compactMap { $0.listener.gateReductions()["t1"] }.max()
    }

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let gate = try MixReaderNoiseGateTests.gate()
        try await mix.expectAPreviewWithNoEditAndNoSave(effect, gate) { monitor, feed, plays, message in
            let wanted: Float? = plays ? 0 : nil
            await until(message) {
                _ = feed.play(monitor.input)
                return monitorCut(monitor.studio) == wanted
            }
        }
    }

    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        try await mix.expectATakeRefusesThePreviewAndTheEdit(effect, MixReaderNoiseGateTests.gate(-40, 10))
    }
}
