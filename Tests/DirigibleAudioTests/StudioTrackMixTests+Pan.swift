import DirigibleCore
import Testing

@testable import DirigibleAudio

/// C11 of run track-pan: the pan of a track changes while a take records (decision 0085 D8), as
/// the gain does.
extension StudioTrackMixTests {
    func pan(_ position: Int) -> TrackPan { try! TrackPan(position) }

    @Test func aPanOverTwoTracksDuringATakeIsOneUndoEntry() async throws {
        let take = try await openTakeStudio()
        let (studio, hal) = (take.studio, take.hal)
        try await startTake(studio)
        let before = studio.history.entries.count

        try studio.changeMix(.pans(["t1": pan(-30), "t2": pan(40)]))

        #expect(studio.session.track("t1")?.pan == pan(-30), "C11: t1 gets its pan during the take")
        #expect(studio.session.track("t2")?.pan == pan(40), "C11: t2 gets its pan in the same change")
        #expect(studio.history.entries.count == before + 1, "C11: one change is one undo entry")
        #expect(studio.transport == .recording(take: 1), "C11: the take goes on: \(studio.transport)")
        await play(hal, dBFS: -.infinity)
        try await studio.stopRecording()
        try studio.undo()
        try studio.undo()
        #expect(studio.session.track("t1")?.pan == .center, "C11: one undo gives t1 back")
        #expect(studio.session.track("t2")?.pan == .center, "C11: the same undo gives t2 back")
        await take.studio.settle()
    }

    /// The change after a drag joins the edit of the drag: the reset of a dial double-click.
    @Test func aJoinedPanDuringATakeJoinsTheLastUndoEntry() async throws {
        let take = try await openTakeStudio()
        let (studio, hal) = (take.studio, take.hal)
        try await startTake(studio)
        try studio.changeMix(.pans(["t1": pan(-30)]))
        #expect(studio.session.track("t1")?.pan == pan(-30), "C11: the first change sets the pan")
        let (revision, entries) = (studio.sessionRevision, studio.history.entries.count)

        try studio.changeMix(.pans(["t1": pan(50)]), joining: revision)

        #expect(studio.session.track("t1")?.pan == pan(50), "C11: the joined change sets the pan")
        #expect(studio.history.entries.count == entries, "C11: the joined change adds no undo entry")
        await play(hal, dBFS: -.infinity)
        try await studio.stopRecording()
        try studio.undo()
        try studio.undo()
        #expect(studio.session.track("t1")?.pan == .center, "C11: one undo gives back the pan before both")
        #expect(!studio.canUndo, "C11: the two changes are one undo entry")
        await take.studio.settle()
    }

    @Test func aPanOfAnUnknownTrackThrowsAndChangesNothing() async throws {
        let take = try await openTakeStudio()
        let studio = take.studio
        try await startTake(studio)
        let (session, entries) = (studio.session, studio.history.entries.count)

        #expect(throws: StudioError.self, "C11: an unknown track") {
            try studio.changeMix(.pans(["t1": pan(-30), "nope": pan(30)]))
        }

        let same = studio.session == session
        #expect(same, "C11: the refused change changed the session")
        #expect(studio.history.entries.count == entries, "C11: the refused change made an undo entry")
        await play(take.hal, dBFS: -.infinity)
        try await studio.stopRecording()
        await take.studio.settle()
    }
}
