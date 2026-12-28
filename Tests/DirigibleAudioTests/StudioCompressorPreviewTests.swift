import DirigibleCore
import Testing

@testable import DirigibleAudio

/// C12 of run track-compressor (decision 0084 D7): a dial drag step plays in the Player and the
/// record monitor with no edit and no save, `endPreview` plays the session compressor again, and a
/// take refuses the preview and the compressor edit, as it refuses an EQ. Fixture: the monitor of
/// `StudioListenMixTests` (`t1` on `duo` channel 1). `ToneFeed` is over the 20 dB cap of amount 100,
/// so the 5 kHz sine plays at the makeup gain minus the cap: -14.0 dB.
@MainActor
struct StudioCompressorPreviewTests {
    let mix = StudioListenMixTests()
    let effect = StudioListenMixTests.PreviewedEffect<TrackCompressor>(
        off: .off, value: \.compressor,
        preview: { studio, compressor, track in try studio.preview(.compressor(compressor), track: track) },
        edit: { session, compressor throws(SessionError) in try session.setCompressor(["t1": compressor]) })

    /// The compressor of `t1` in the session of the Player.
    private func played(_ studio: Studio) async -> TrackCompressor? {
        await studio.play.player?.session.track("t1")?.compressor
    }

    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        try await mix.expectATakeRefusesThePreviewAndTheEdit(effect, MixReaderCompressorTests.compressor(60))
    }
}
