import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C10 of run track-pan (decision 0085 D8): a dial drag step plays its pan in the Player and the
/// record monitor with no edit and no save, also during a take, as a fader drag does. Fixture: the
/// monitor of `StudioListenMixTests` (`t1` on `duo` channel 1, input 0.5, at the center).
@MainActor
struct StudioPanPreviewTests {
    let mix = StudioListenMixTests()
    let left = try! TrackPan(-100)

    /// Waits until the monitor plays 0.5 times the factors of `pan` on a mono track.
    func untilMonitor(_ monitor: StudioListenMixTests.Monitor, _ pan: TrackPan, _ message: String) async {
        let factors = pan.factors(for: .mono)
        let expected = (left: Float(0.5 * factors.left), right: Float(0.5 * factors.right))
        await until(message) {
            let played = mix.level(of: monitor)
            return abs(played.left - expected.left) < 1e-4 && abs(played.right - expected.right) < 1e-4
        }
    }

    func untilPlayer(_ studio: Studio, _ track: TrackID, _ pan: TrackPan, _ message: String) async {
        _ = await untilHolds(message) { await studio.play.player?.session.track(track)?.pan == pan }
    }

    @Test func aPreviewPlaysWithNoEditAndNoSave() async throws {
        for start in StudioListenMixTests.Start.allCases {
            let monitor = try await mix.openMonitor(start)
            let studio = monitor.studio
            let saves = OSAllocatedUnfairLock(initialState: 0)
            let save = studio.environment.saveSession
            studio.environment.saveSession = { [saves] session, lock throws(SessionFileError) in
                saves.withLock { $0 += 1 }
                return try await save(session, lock)
            }
            let (revision, canUndo) = (studio.sessionRevision, studio.canUndo)

            try studio.preview(.pan(left), track: "t1")

            #expect(!studio.saveWaits, "C10: \(start) a preview scheduled a save")
            await untilMonitor(monitor, left, "C10: \(start) the monitor plays the preview")
            if start == .play { await untilPlayer(studio, "t1", left, "C10: the Player plays the preview") }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "C10: \(start) a preview edited")
            #expect(studio.session.track("t1")?.pan == .center, "C10: \(start) the session keeps its pan")

            studio.endPreview()

            await untilMonitor(monitor, .center, "C10: \(start) endPreview plays the session pan")
            if start == .play { await untilPlayer(studio, "t1", .center, "C10: endPreview gives the Player the pan") }
            #expect(saves.withLock { $0 } == 0, "C10: \(start) a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost"))) {
                try studio.preview(.pan(left), track: "ghost")
            }
            await studio.settle()
        }
    }

    /// A drag step during a take moves the monitor, makes no edit, and the take goes on, as a fader
    /// drag step does (`checkMixChange`).
    @Test func aPreviewActsDuringATake() async throws {
        let monitor = try await mix.openMonitor(.stopped)
        let studio = monitor.studio
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        try studio.preview(.pan(left), track: "t1")

        await untilMonitor(monitor, left, "C10: a drag step during the take moves the monitor")
        #expect(studio.session == before, "C10: a drag step is no edit")
        studio.endPreview()
        await untilMonitor(monitor, .center, "C10: the end of a drag with no change plays the session pan")

        try studio.preview(.gain(Gain(dB: -12)!), track: "t1")

        await mix.untilLevel(
            monitor, 0.5 * StudioListenMixTests.minus12, "a fader drag step during the take moves the monitor")
        #expect(studio.session == before, "a fader drag step is no edit")
        studio.endPreview()
        await mix.untilLevel(monitor, 0.5, "the end of a fader drag plays the session gain")
        #expect(studio.transport == .recording(take: 1), "C10: the take goes on: \(studio.transport)")
        await studio.settle()
    }

    /// An edit by another actor during the drag sends the session again: the Player keeps the
    /// dragged pan, and `endPreview` gives it the session pan.
    @Test func anEditDuringAPreviewKeepsTheDraggedPan() async throws {
        let monitor = try await mix.openMonitor(.play)
        let studio = monitor.studio
        try studio.preview(.pan(left), track: "t1")
        await untilPlayer(studio, "t1", left, "the preview reaches the Player")

        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setGain(Gain(dB: -6)!, track: "t1")
        }
        _ = await untilHolds("the edit reaches the Player") {
            await studio.play.player?.session.track("t1")?.gain == Gain(dB: -6)
        }
        #expect(await studio.play.player?.session.track("t1")?.pan == left, "C10: the Player keeps the dragged pan")

        studio.endPreview()
        await untilPlayer(studio, "t1", .center, "C10: endPreview gives the session pan")
        await studio.settle()
    }

    /// A track removed during the drag drops the preview with no trap: the Player gets the session
    /// with no such track, and `endPreview` ends the drag.
    @Test func aTrackRemovedDuringAPreviewDropsIt() async throws {
        let monitor = try await mix.openMonitor(.play)
        let studio = monitor.studio
        try studio.preview(.pan(left), track: "t2")
        await untilPlayer(studio, "t2", left, "the preview reaches the Player")

        try studio.edit(ripple: false) { session throws(SessionError) in try session.removeTrack("t2") }

        _ = await untilHolds("C10: the Player drops the removed track") {
            await studio.play.player?.session.track("t2") == nil
        }
        studio.endPreview()
        #expect(studio.play.preview == nil, "C10: endPreview ends the drag")
        await untilMonitor(monitor, .center, "C10: t1 keeps its pan")
        await studio.settle()
    }
}
