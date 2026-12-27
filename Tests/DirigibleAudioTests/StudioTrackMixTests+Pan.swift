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
}
