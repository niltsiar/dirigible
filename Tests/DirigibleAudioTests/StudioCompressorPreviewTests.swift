import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C12 of run track-compressor (decision 0084 D7): a dial drag step plays in the Player and the
/// record monitor with no edit and no save, `endPreview` plays the session compressor again, and a
/// take refuses the preview and the compressor edit, as it refuses an EQ. Fixture: the monitor of
/// `StudioListenMixTests` (`t1` on `duo` channel 1). `ToneFeed` is over the 20 dB cap of amount 100,
/// so the 5 kHz sine plays at the makeup gain minus the cap: -14.0 dB.
@MainActor
struct StudioCompressorPreviewTests {
    let mix = StudioListenMixTests()

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let compressor = try MixReaderCompressorTests.compressor(100)
        for start in StudioListenMixTests.Start.allCases {
            let monitor = try await mix.openMonitor(start)
            let studio = monitor.studio
            let feed = ToneFeed(rate: 48_000)
            let saves = OSAllocatedUnfairLock(initialState: 0)
            let save = studio.environment.saveSession
            studio.environment.saveSession = { [saves] session, lock throws(SessionFileError) in
                saves.withLock { $0 += 1 }
                return try await save(session, lock)
            }
            let (revision, canUndo) = (studio.sessionRevision, studio.canUndo)

            try studio.previewCompressor(compressor, track: "t1")

            #expect(!studio.saveWaits, "C12: \(start) a preview scheduled a save")
            await mix.untilTone(monitor, feed, -14.0, within: 0.01, "C12: \(start) the monitor plays the preview")
            if start == .play {
                _ = await untilHolds("C12: the Player plays the preview") {
                    await studio.play.player?.session.track("t1")?.compressor == compressor
                }
            }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "C12: \(start) a preview edited")
            #expect(studio.session.track("t1")?.compressor == .off, "C12: \(start) the session keeps its compressor")

            studio.endPreview()

            await mix.untilTone(monitor, feed, 0, within: 0.01, "C12: \(start) endPreview plays the session compressor")
            if start == .play {
                _ = await untilHolds("C12: endPreview gives the Player the session compressor") {
                    await studio.play.player?.session.track("t1")?.compressor == .off
                }
            }
            #expect(saves.withLock { $0 } == 0, "C12: \(start) a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost"))) {
                try studio.previewCompressor(compressor, track: "ghost")
            }
            await studio.settle()
        }
    }

    /// On the idle studio, a preview and a compressor edit succeed. During a take, both throw
    /// `busy`, change nothing, and the take goes on.
    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        let compressor = try MixReaderCompressorTests.compressor(60)
        try studio.previewCompressor(compressor, track: "t1")
        studio.endPreview()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setCompressor(["t1": compressor])
        }
        #expect(studio.session.track("t1")?.compressor == compressor, "C12: the idle studio takes the edit")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        #expect(throws: StudioError.busy, "C12: a preview during a take") {
            try studio.previewCompressor(.off, track: "t1")
        }
        #expect(throws: StudioError.busy, "C12: a compressor edit during a take") {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.setCompressor(["t1": .off]) }
        }
        #expect(studio.session == before && studio.transport == .recording(take: 1), "\(studio.transport)")
        await studio.settle()
    }
}
