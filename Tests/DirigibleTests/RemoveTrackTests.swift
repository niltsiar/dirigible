import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Edit-commands criterion 22: Remove Track on a real Studio with the counting HAL. The package of
/// `EditTakeTests` has t1 and t2 on channels 1 and 2 of `duo`; both arm at the open.
extension EditTakeTests {
    /// Records 0.5 s on the armed tracks and stops with `Clips/` at mode 0500, so the finalize
    /// throws and the take stays pending. `Clips/` is writable again when this returns.
    func pendingTake(_ model: SessionWindow, _ studio: Studio) async throws {
        studio.environment = hal.environment
        let clips = model.url.appending(path: clipsFolderName)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        await model.record()
        await hal.feed(seconds: 0.5)
        chmod(clips.path, 0o500)
        defer { chmod(clips.path, 0o755) }
        await model.stop()
        await until("the finalize fails") { studio.transport == .idle }
        try #require(studio.pendingTake != nil)
    }

    /// Control: a remove that drops the armed entry too loses t1 from the armed set.
    @Test(.tags(.goodTest)) func theDraftDropsAndTheArmedSetStays() async throws {
        let (model, studio, _, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        // Both tracks are on channel 1 of mic, so the open arms only t1 (code gate E1). Channel 2
        // arms t2 too.
        model.setRoute(.mono(2), device: InputDevice.placeholder(uid: "mic", channels: 2), track: "t2")
        model.drafts = ["t1": "Host", "t2": "Guest"]
        model.timeline.marks = Marks(tracks: ["t1"])

        model.run(.removeTrack)
        model.confirmRemoveTracks(["t1"])

        #expect(studio.session.tracks.map(\.id) == ["t2"])
        #expect(model.drafts == ["t2": "Guest"])
        #expect(model.armed == ["t1", "t2"])
        await model.close()
    }

    /// Control: a remove that drops the armed entry too records nothing on t1 after the undo.
    @Test func undoAfterRemoveTrackRecordsOnTheArmedTrack() async throws {
        let model = await app.open(try await package())
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment = hal.environment
        model.timeline.marks = Marks(tracks: ["t1"])
        model.run(.removeTrack)
        model.confirmRemoveTracks(["t1"])
        model.undo()

        await model.record()
        #expect(studio.transport == .recording(take: 1))
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }

        #expect(studio.session.track("t1")?.clips.contains { $0.file != "f1" && $0.length > .zero } == true)
        await model.close()
    }

    /// C17: the menu of a selected row removes the selected tracks. The menu of another row first
    /// selects that row alone, and then removes only its track; a selected row keeps the selection.
    @Test func theHeaderMenuOfASelectedRowRemovesTheSelection() async throws {
        let (model, studio, _, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 4, seconds: 60))
        model.timeline.marks = Marks(tracks: ["t1", "t2"])

        model.showHeaderMenu("t2")
        #expect(model.timeline.marks == Marks(tracks: ["t1", "t2"]), "a selected row keeps the selection")
        model.removeFromHeader("t2")
        #expect(model.alert == .confirmRemoveTracks(["t1", "t2"]))
        model.confirmRemoveTracks(["t1", "t2"])
        #expect(studio.session.tracks.map(\.id) == ["t3", "t4"])

        model.showHeaderMenu("t4")
        #expect(model.timeline.marks == Marks(tracks: ["t4"]), "the menu selects its row first")
        model.timeline.marks = Marks(tracks: ["t3"])
        model.removeFromHeader("t4")
        #expect(model.alert == .confirmRemoveTracks(["t4"]), "a row that is not selected removes its track")
        await model.close()
    }
}
