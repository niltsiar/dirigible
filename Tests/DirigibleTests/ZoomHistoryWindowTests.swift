import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// Timeline-navigation criteria N9 to N11 in the window: H and back, Zoom Back and Forward, their
/// dim state, smart zoom, and the VoiceOver value change of a stroke. 2 tracks of a 60 s clip.
@Suite(.serialized) @MainActor struct ZoomHistoryWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let lanes = try await openLanes(app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        lanes.3.viewWillMove(toWindow: nil)
        return lanes
    }

    func zoom(_ view: TimelineScrollView) -> Zoom {
        Zoom(scale: TimelineScale(framesPerPoint: view.framesPerPoint), origin: view.origin)
    }

    /// U3: H shows the selection and a second H goes back; with no selection, H fits the session.
    @Test func hZoomsAndGoesBack() async throws {
        let (model, _, _, view) = try await open()
        model.run(.zoomIn)
        let start = zoom(view)
        model.timeline.marks = Marks(inPoint: 480_000, outPoint: 960_000, tracks: ["t1"])
        model.run(.zoomToSelection)
        #expect(abs(view.origin - 456_000) <= view.framesPerPoint)
        model.run(.zoomToSelection)
        #expect(zoom(view) == start, "an unchanged view goes back")
        model.timeline.marks = Marks()
        model.run(.zoomToSelection)
        #expect(
            view.origin == 0 && view.framesPerPoint > start.scale.framesPerPoint, "H with no selection fits the session"
        )
        model.run(.zoomToSelection)
        #expect(zoom(view) == start, "H with no selection goes back")
        await model.close()
    }

    /// Code gate 1 item 6: the window keeps one history. When SwiftUI makes a new pane (the tracks
    /// go and an undo brings them back), Zoom Back still walks the views before the new pane.
    /// Code gate 2 item 4: the new pane shows the last view of the window, not a new fit, which
    /// would be a zoom with no entry.
    @Test func aNewPaneKeepsTheHistory() async throws {
        let (model, studio, window, old) = try await open()
        model.run(.zoomIn)
        let zoomed = zoom(old)
        model.run(.zoomIn)
        let last = zoom(old)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.removeTrack("t1")
            try s.removeTrack("t2")
        }
        await until("the empty session shows no lanes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return old.window == nil
        }
        model.undo()
        await until("a new pane shows the lanes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.timelineView.map { $0 !== old && $0.window != nil } ?? false
        }
        let view = try #require(model.timelineView)
        view.viewWillMove(toWindow: nil)
        #expect(
            view.framesPerPoint == last.scale.framesPerPoint && abs(view.origin - last.origin) <= view.framesPerPoint,
            "the new pane shows the last view of the window")
        #expect(model.isOn(.zoomBack), "Zoom Back is on")
        model.run(.zoomBack)
        #expect(zoom(view) == zoomed, "Zoom Back in the new pane gives the view before")
        model.run(.zoomForward)
        #expect(view.framesPerPoint == last.scale.framesPerPoint, "Zoom Forward gives the last view again")
        await model.close()
    }

    /// Code gate 2 item 4: a new pane clamps the last view of the window to its session. The
    /// view is on the last page of 60 s; the new session has one empty track (10 s + 2%), so the
    /// farthest zoom is its fit at 0.
    @Test func aNewPaneClampsTheLastViewToItsSession() async throws {
        let (model, studio, window, old) = try await open()
        model.run(.zoomIn)
        old.scroll(toFrame: 2_800_000)
        #expect(old.origin > 2_000_000)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.removeTrack("t1")
            try s.removeTrack("t2")
        }
        await until("the empty session shows no lanes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return old.window == nil
        }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.addTrack("t3", name: "T3", layout: .mono) }
        await until("a new pane shows the lanes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.timelineView.map { $0 !== old && $0.window != nil } ?? false
        }
        let view = try #require(model.timelineView)
        view.viewWillMove(toWindow: nil)
        #expect(view.origin == 0, "the new pane clamps the last view to its session")
        #expect(abs(view.visibleFrames - 489_600) <= view.framesPerPoint, "the fit of 10 s + 2%")
        await model.close()
    }

    /// U11 (N11): at the fit, smart zoom shows the clip under the pointer; again, it fits.
    @Test func smartZoomShowsTheClipUnderThePointer() async throws {
        let (model, studio, _, view) = try await open()
        try studio.edit(ripple: false) { s throws(SessionError) in _ = try s.splitClips(at: [960_000], on: ["t1"]) }
        await until("the lanes show the split") { view.lanes.inputs?.session == studio.session }
        let fit = zoom(view)
        view.smartZoom(at: NSPoint(x: 100, y: 10))
        #expect(abs(view.origin - 0) <= view.framesPerPoint, "smart zoom shows the clip under the pointer")
        #expect(abs(view.visibleFrames - 1_056_000) <= view.framesPerPoint, "the clip with 5% each side")
        view.smartZoom(at: NSPoint(x: 100, y: 10))
        #expect(zoom(view) == fit)
        await model.close()
    }
}
