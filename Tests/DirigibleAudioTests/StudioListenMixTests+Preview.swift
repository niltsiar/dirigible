import DirigibleCore
import Testing
import os

@testable import DirigibleAudio

/// The rules of a live preview, for the preview suite of each track effect.
extension StudioListenMixTests {
    /// A track effect with a live preview: its value with no effect, and its property, preview, and edit
    /// on `t1`.
    struct PreviewedEffect<Value: Equatable> {
        let off: Value
        let value: KeyPath<Track, Value>
        let preview: @MainActor (Studio, Value, TrackID) throws -> Void
        let edit: (inout Session, Value) throws(SessionError) -> Void
    }

    /// Stopped and in play, a preview of `new` plays in the Player and the monitor with no edit and no
    /// save, and `endPreview` plays the session value again. `untilPlays` waits until the monitor plays
    /// the preview (true) or no effect (false).
    func expectAPreviewWithNoEditAndNoSave<Value>(
        _ effect: PreviewedEffect<Value>, _ new: Value,
        untilPlays: @MainActor (Monitor, ToneFeed, Bool, String) async -> Void
    ) async throws {
        for start in Start.allCases {
            let monitor = try await openMonitor(start)
            let studio = monitor.studio
            let feed = ToneFeed(rate: 48_000)
            let saves = OSAllocatedUnfairLock(initialState: 0)
            let save = studio.environment.saveSession
            studio.environment.saveSession = { [saves] session, lock throws(SessionFileError) in
                saves.withLock { $0 += 1 }
                return try await save(session, lock)
            }
            let (revision, canUndo) = (studio.sessionRevision, studio.canUndo)

            try effect.preview(studio, new, "t1")

            #expect(!studio.saveWaits, "\(start): a preview scheduled a save")
            await untilPlays(monitor, feed, true, "\(start): the monitor plays the preview")
            if start == .play {
                await untilHolds("the Player plays the preview") {
                    await studio.play.player?.session.track("t1")?[keyPath: effect.value] == new
                }
            }
            #expect(studio.sessionRevision == revision && studio.canUndo == canUndo, "\(start): a preview edited")
            let kept = studio.session.track("t1")?[keyPath: effect.value] == effect.off
            #expect(kept, "\(start): the session keeps its value")

            studio.endPreview()

            await untilPlays(monitor, feed, false, "\(start): endPreview plays the session value")
            if start == .play {
                await untilHolds("endPreview gives the Player the session value") {
                    await studio.play.player?.session.track("t1")?[keyPath: effect.value] == effect.off
                }
            }
            #expect(saves.withLock { $0 } == 0, "\(start): a preview saved")
            #expect(throws: StudioError.session(.unknownTrack("ghost")), "\(start): a preview of no track") {
                try effect.preview(studio, new, "ghost")
            }
            await studio.settle()
        }
    }

    /// On the idle studio, a preview and an edit to `new` succeed. During a take, both throw `busy`,
    /// change nothing, and the take goes on.
    func expectATakeRefusesThePreviewAndTheEdit<Value>(_ effect: PreviewedEffect<Value>, _ new: Value) async throws {
        let monitor = try await openMonitor(.stopped)
        let studio = monitor.studio
        try effect.preview(studio, new, "t1")
        studio.endPreview()
        try studio.edit(ripple: false) { session throws(SessionError) in try effect.edit(&session, new) }
        #expect(studio.session.track("t1")?[keyPath: effect.value] == new, "the idle studio takes the edit")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(studio.transport == .recording(take: 1), "the take records")
        let before = studio.session

        #expect(throws: StudioError.busy, "a preview during a take") { try effect.preview(studio, effect.off, "t1") }
        #expect(throws: StudioError.busy, "an edit during a take") {
            try studio.edit(ripple: false) { session throws(SessionError) in try effect.edit(&session, effect.off) }
        }
        #expect(studio.session == before && studio.transport == .recording(take: 1), "\(studio.transport)")
        await studio.settle()
    }
}
