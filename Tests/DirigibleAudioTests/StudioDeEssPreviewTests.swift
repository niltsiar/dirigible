import DirigibleCore
import Testing

@testable import DirigibleAudio

/// C12 of run live-deess (decision 0086): a slider drag step plays in the Player and the record
/// monitor with no edit and no save, `endPreview` plays the session de-ess again, and a take
/// refuses the preview and the de-ess edit, as it refuses a compressor. Fixture: the monitor of
/// `StudioListenMixTests` (`t1` on `duo` channel 1). `ToneFeed` at 2,000 Hz and 40 dB plays 5 kHz at
/// the level of `toneFeedDeEss`.
@MainActor
struct StudioDeEssPreviewTests {
    let mix = StudioListenMixTests()
    let effect = StudioListenMixTests.PreviewedEffect<TrackDeEss>(
        off: .off, value: \.deess, preview: { studio, deess, track in try studio.previewDeEss(deess, track: track) },
        edit: { session, deess throws(SessionError) in try session.setDeEss(["t1": deess]) })

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let deess = try MixReaderDeEssTests.deess(2_000, 40)
        let wanted = toneFeedDeEss(rate: 48_000, hertz: 2_000, decibels: 40).level
        try await mix.expectAPreviewWithNoEditAndNoSave(effect, deess) { monitor, feed, plays, message in
            await mix.untilTone(monitor, feed, plays ? wanted : 0, within: 0.02, message)
        }
    }

    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        try await mix.expectATakeRefusesThePreviewAndTheEdit(effect, MixReaderDeEssTests.deess(6_000, 12))
    }
}
