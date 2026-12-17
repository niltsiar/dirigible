import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C12 of run live-deess (decision 0086): a slider drag step plays in the Player and the record
/// monitor with no edit and no save, `endPreview` plays the session de-ess again, and a take
/// refuses the preview and the de-ess edit, as it refuses a compressor. Fixture: the monitor of
/// `StudioListenMixTests` (`t1` on `duo` channel 1). `ToneFeed` at 2,000 Hz and 40 dB plays 5 kHz at
/// the level of `toneFeedDeEss`.
@MainActor
struct StudioDeEssPreviewTests {
    let mix = StudioListenMixTests()

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let deess = try MixReaderDeEssTests.deess(2_000, 40)
        let wanted = toneFeedDeEss(rate: 48_000, hertz: 2_000, decibels: 40).level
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

            try studio.previewDeEss(deess, track: "t1")

            #expect(!studio.saveWaits, "C12: \(start) a preview scheduled a save")
            await mix.untilTone(monitor, feed, wanted, within: 0.02, "C12: \(start) the monitor plays the preview")
            if start == .play {
                _ = await untilHolds("C12: the Player plays the preview") {
                    await studio.play.player?.session.track("t1")?.deess == deess
                }
            }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "C12: \(start) a preview edited")
            #expect(studio.session.track("t1")?.deess == .off, "C12: \(start) the session keeps its de-ess")

            studio.endPreview()

            await mix.untilTone(monitor, feed, 0, within: 0.02, "C12: \(start) endPreview plays the session de-ess")
            if start == .play {
                _ = await untilHolds("C12: endPreview gives the Player the session de-ess") {
                    await studio.play.player?.session.track("t1")?.deess == .off
                }
            }
            #expect(saves.withLock { $0 } == 0, "C12: \(start) a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost"))) {
                try studio.previewDeEss(deess, track: "ghost")
            }
            await studio.settle()
        }
    }

    /// On the idle studio, a preview and a de-ess edit succeed. During a take, both throw `busy`,
    /// change nothing, and the take goes on.
    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        let deess = try MixReaderDeEssTests.deess(6_000, 12)
        try studio.previewDeEss(deess, track: "t1")
        studio.endPreview()
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setDeEss(["t1": deess]) }
        #expect(studio.session.track("t1")?.deess == deess, "C12: the idle studio takes the edit")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        #expect(throws: StudioError.busy, "C12: a preview during a take") {
            try studio.previewDeEss(.off, track: "t1")
        }
        #expect(throws: StudioError.busy, "C12: a de-ess edit during a take") {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.setDeEss(["t1": .off]) }
        }
        #expect(studio.session == before && studio.transport == .recording(take: 1), "\(studio.transport)")
        await studio.settle()
    }
}
