import DirigibleCore
import Foundation
import Testing
import os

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

    /// The noise gate cut of `t1` that the record monitor reads, also during play: nil when the
    /// monitor plays no noise gate.
    func monitorCut(_ studio: Studio) -> Float? {
        studio.listeners.values.compactMap { $0.listener.gateReductions()["t1"] }.max()
    }

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        let gate = try MixReaderNoiseGateTests.gate()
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

            try studio.previewNoiseGate(gate, track: "t1")

            #expect(!studio.saveWaits, "C12: \(start) a preview scheduled a save")
            await until("C12: \(start) the monitor plays the preview") {
                _ = feed.play(monitor.input)
                return monitorCut(studio) == 0
            }
            if start == .play {
                _ = await untilHolds("C12: the Player plays the preview") {
                    await studio.play.player?.session.track("t1")?.noiseGate == gate
                }
            }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "C12: \(start) a preview edited")
            #expect(studio.session.track("t1")?.noiseGate == .off, "C12: \(start) the session keeps its noise gate")

            studio.endPreview()

            await until("C12: \(start) endPreview plays the session noise gate") {
                _ = feed.play(monitor.input)
                return monitorCut(studio) == nil
            }
            if start == .play {
                _ = await untilHolds("C12: endPreview gives the Player the session noise gate") {
                    await studio.play.player?.session.track("t1")?.noiseGate == .off
                }
            }
            #expect(saves.withLock { $0 } == 0, "C12: \(start) a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost"))) {
                try studio.previewNoiseGate(gate, track: "ghost")
            }
            await studio.settle()
        }
    }

    /// On the idle studio, a preview and a noise gate edit succeed. During a take, both throw
    /// `busy`, change nothing, and the take goes on.
    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        let gate = try MixReaderNoiseGateTests.gate(-40, 10)
        try studio.previewNoiseGate(gate, track: "t1")
        studio.endPreview()
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setNoiseGate(["t1": gate]) }
        #expect(studio.session.track("t1")?.noiseGate == gate, "C12: the idle studio takes the edit")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        #expect(throws: StudioError.busy, "C12: a preview during a take") {
            try studio.previewNoiseGate(.off, track: "t1")
        }
        #expect(throws: StudioError.busy, "C12: a noise gate edit during a take") {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.setNoiseGate(["t1": .off]) }
        }
        #expect(studio.session == before && studio.transport == .recording(take: 1), "\(studio.transport)")
        await studio.settle()
    }
}
