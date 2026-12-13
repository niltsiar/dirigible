import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C14 a of run track-eq (decision 0083 D7): an EQ drag step plays in the Player and the record
/// monitor with no edit and no save, `endPreview` plays the session EQ again, and a take refuses the
/// preview and the EQ edit, as it refuses a match. Fixture: the monitor of `StudioListenMixTests`
/// (`t1` on `duo` channel 1). A cookbook peak plays its gain at its center: +3.0 dB at 5 kHz.
@MainActor
struct StudioEQPreviewTests {
    let mix = StudioListenMixTests()
    static let peak = Spec(mid: (5_000, 30, 300))

    /// Waits until the monitor plays the 5 kHz sine of `feed` at `decibels` within 0.01 dB.
    func untilTone(_ monitor: StudioListenMixTests.Monitor, _ feed: ToneFeed, _ decibels: Double, _ message: String)
        async -> Bool
    {
        await untilHolds(message) {
            let played: Double = feed.play(monitor.input).decibels
            return abs(played - decibels) <= 0.01
        }
    }

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        for start in StudioListenMixTests.Start.allCases {
            let monitor = try await mix.openMonitor(start)
            let studio = monitor.studio
            let feed = ToneFeed(rate: 48_000)
            let eq = try Self.peak.eq()
            let saves = OSAllocatedUnfairLock(initialState: 0)
            let save = studio.environment.saveSession
            studio.environment.saveSession = { [saves] session, lock throws(SessionFileError) in
                saves.withLock { $0 += 1 }
                return try await save(session, lock)
            }
            let (revision, canUndo) = (studio.sessionRevision, studio.canUndo)

            try studio.previewEQ(eq, track: "t1")

            #expect(!studio.saveWaits, "C14 a: \(start) a preview scheduled a save")
            guard await untilTone(monitor, feed, 3.0, "C14 a: \(start) the monitor plays the preview") else { return }
            if start == .play {
                let played = await untilHolds("C14 a: the Player plays the preview") {
                    await studio.play.player?.session.track("t1")?.eq == eq
                }
                guard played else { return }
            }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "C14 a: \(start) a preview edited")
            #expect(studio.session.track("t1")?.eq == .flat, "C14 a: \(start) the session keeps its EQ")

            studio.endPreview()

            guard await untilTone(monitor, feed, 0, "C14 a: \(start) endPreview plays the session EQ") else { return }
            if start == .play {
                _ = await untilHolds("C14 a: endPreview gives the Player the session EQ") {
                    await studio.play.player?.session.track("t1")?.eq == .flat
                }
            }
            #expect(saves.withLock { $0 } == 0, "C14 a: \(start) a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost"))) { try studio.previewEQ(eq, track: "ghost") }
            await studio.settle()
        }
    }

    /// On the idle studio, a preview and an EQ edit succeed. During a take, both throw `busy`,
    /// change nothing, and the take goes on.
    @Test func aTakeRefusesThePreviewAndTheEdit() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        let eq = try Self.peak.eq()
        try studio.previewEQ(eq, track: "t1")
        studio.endPreview()
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setEQ(["t1": eq]) }
        #expect(studio.session.track("t1")?.eq == eq, "C14 a: the idle studio takes the EQ edit")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        #expect(throws: StudioError.busy, "C14 a: a preview during a take") {
            try studio.previewEQ(.flat, track: "t1")
        }
        #expect(throws: StudioError.busy, "C14 a: an EQ edit during a take") {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.setEQ(["t1": .flat]) }
        }
        #expect(studio.session == before && studio.transport == .recording(take: 1), "\(studio.transport)")
        await studio.settle()
    }
}
