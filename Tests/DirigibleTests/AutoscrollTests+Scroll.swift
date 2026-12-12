import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Release 8 hardening C9: each scroll of the lanes during a drag sends the drag again at the held
/// pointer, so the preview after the scroll is where the mouse-up drops the edit (0025 Autoscroll).
extension AutoscrollTests {
    /// A drag on lane 1 (`ruler`: on the time ruler) from the document x `from` to `to`, then
    /// `scroll`, then the mouse-up at the window point of the drag: `value` of the preview after
    /// the scroll, and of the session after the drop.
    func dragAndScroll<Value: Equatable>(
        _ view: TimelineScrollView, _ studio: Studio, ruler: Bool = false, from: Double, to: Double,
        value: (Session) -> Value?, scroll: () -> Void
    ) throws -> (preview: Value, dropped: Value) {
        func event(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
            try ruler ? rulerMouse(type, x, 10, in: view) : mouse(type, NSPoint(x: x, y: 10), in: view)
        }
        let target: NSView = ruler ? view.ruler : view.lanes
        let held = view.lanes.convert(NSPoint(x: to, y: 0), to: nil)
        let start = value(studio.session)
        target.mouseDown(with: try event(.leftMouseDown, from))
        target.mouseDragged(with: try event(.leftMouseDragged, to))
        try #require(view.lanes.inputs.flatMap { value($0.session) } != start, "the drag shows a preview")
        let origin = view.origin
        scroll()
        try #require(view.origin != origin, "the lanes scrolled")
        let preview = try #require(view.lanes.inputs.flatMap { value($0.session) })
        target.mouseUp(with: try event(.leftMouseUp, Double(view.lanes.convert(held, from: nil).x)))
        return (preview, try #require(value(studio.session)))
    }

    nonisolated static func c1Start(_ session: Session) -> Frames? { session.clip("c1")?.clip.start }

    @Test func aScrollDuringAClipDragDropsWhereThePreviewShows() async throws {
        let (model, studio, window, view) = try await lanes()
        let drop = try dragAndScroll(view, studio, from: 100, to: 300, value: Self.c1Start) {
            view.scroll(toFrame: 400 * 512)
        }
        #expect(drop.preview == drop.dropped, "the preview after the scroll is where the mouse-up drops the edit")
        window.close()
        await model.close()
    }

    @Test func aScrollDuringAFlagDragDropsWhereThePreviewShows() async throws {
        let (model, studio, window, view) = try await lanes()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m", name: "M", position: 51_200, kind: .marker))
        }
        view.update(laneInputs(model, studio))
        let drop = try dragAndScroll(
            view, studio, ruler: true, from: 101, to: 300, value: { $0.markers["m"]?.position },
            scroll: { view.scroll(toFrame: 400 * 512) })
        #expect(drop.preview == drop.dropped, "the preview after the scroll is where the mouse-up drops the edit")
        window.close()
        await model.close()
    }

    /// Reverse play with the head 10 pt right of the left edge (origin 400 pt): the follow turns
    /// the page to 0. The first tick only takes the state.
    @Test func aFollowPageTurnDuringADragDropsWhereThePreviewShows() async throws {
        let (model, studio, window, view) = try await lanes()
        let reverse = Playback.playing(Shuttle(direction: .reverse, rate: .one))
        view.tick(playhead: 210_000, playback: reverse)
        view.scroll(toFrame: 400 * 512)
        let drop = try dragAndScroll(view, studio, from: 450, to: 1400, value: Self.c1Start) {
            view.tick(playhead: 210_000, playback: reverse)
        }
        #expect(view.origin == 0, "the follow turned the page")
        #expect(drop.preview == drop.dropped, "the preview after the scroll is where the mouse-up drops the edit")
        window.close()
        await model.close()
    }

    /// The clip view scrolls as AppKit scrolls it for a wheel or a scroller.
    @Test func aClipViewScrollDuringADragDropsWhereThePreviewShows() async throws {
        let (model, studio, window, view) = try await lanes()
        let drop = try dragAndScroll(view, studio, from: 100, to: 300, value: Self.c1Start) {
            let clip = view.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.minX + 400, y: clip.bounds.minY))
            view.reflectScrolledClipView(clip)
        }
        #expect(drop.preview == drop.dropped, "the preview after the scroll is where the mouse-up drops the edit")
        window.close()
        await model.close()
    }

    /// Esc leaves the gesture active until the mouse-up, so a scroll sends the drag again: it shows
    /// no preview and the mouse-up commits nothing.
    @Test func aScrollAfterEscCommitsNothing() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 100, y: 10), in: view))
        view.lanes.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 300, y: 10), in: view))
        #expect(view.cancelGesture(), "Esc ends the drag")
        view.scroll(toFrame: 400 * 512)
        #expect(view.lanes.inputs?.session == before, "no preview after the scroll")
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 700, y: 10), in: view))
        #expect(studio.session == before && !studio.canUndo, "the mouse-up after Esc commits nothing")
        window.close()
        await model.close()
    }
}
