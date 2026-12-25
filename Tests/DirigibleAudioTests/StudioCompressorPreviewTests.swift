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
        preview: { studio, compressor, track in try studio.previewCompressor(compressor, track: track) },
        edit: { session, compressor throws(SessionError) in try session.setCompressor(["t1": compressor]) })

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let compressor = try MixReaderCompressorTests.compressor(100)
        try await mix.expectAPreviewWithNoEditAndNoSave(effect, compressor) { monitor, feed, plays, message in
            await mix.untilTone(monitor, feed, plays ? -14.0 : 0, within: 0.01, message)
        }
    }

    /// The compressor of `t1` in the session of the Player.
    private func played(_ studio: Studio) async -> TrackCompressor? {
        await studio.play.player?.session.track("t1")?.compressor
    }

    /// C12 a of run release-9-hardening: a seek, a speed change, and a shuttle key in a drag each start
    /// a new play, and each play has the preview. `endPreview` gives the Player the session value.
    @Test func aSeekInADragKeepsThePreview() async throws {
        let monitor = try await mix.openMonitor(.play)
        let studio = monitor.studio
        let compressor = try MixReaderCompressorTests.compressor(100)
        try #require(studio.canChangeSpeed, "the system has the speed unit")
        try studio.previewCompressor(compressor, track: "t1")

        await studio.perform(.seek(.frame(4_800)))
        #expect(await played(studio) == compressor, "C12 a: the play after a seek has the preview")
        await studio.changeSpeed(to: .x150)
        #expect(await played(studio) == compressor, "C12 a: the play after a speed change has the preview")
        await studio.perform(.forward)
        #expect(await played(studio) == compressor, "C12 a: the play after a shuttle key has the preview")
        #expect(studio.playback == .playing(Shuttle(direction: .forward, rate: .two)), "\(studio.playback)")

        studio.endPreview()

        _ = await untilHolds("C12 a: endPreview gives the Player the session compressor") {
            await played(studio) == .off
        }
        await studio.settle()
    }

    /// C12 b of run release-9-hardening: a play from stopped in a drag has the preview until
    /// `endPreview`.
    @Test func aPlayInADragStartsWithThePreview() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        let compressor = try MixReaderCompressorTests.compressor(100)
        await studio.perform(.seek(.start))
        try studio.previewCompressor(compressor, track: "t1")

        await studio.perform(.playStop)

        #expect(studio.playback != .stopped, "control: the play started")
        #expect(await played(studio) == compressor, "C12 b: the play has the preview")

        studio.endPreview()

        _ = await untilHolds("C12 b: endPreview gives the Player the session compressor") {
            await played(studio) == .off
        }
        await studio.settle()
    }

    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        try await mix.expectATakeRefusesThePreviewAndTheEdit(effect, MixReaderCompressorTests.compressor(60))
    }
}
