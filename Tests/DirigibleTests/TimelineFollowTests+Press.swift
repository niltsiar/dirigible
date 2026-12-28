import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The page stays while the mouse button is down, and at a seek of the pointer in the view (right-edits
/// criteria C6 to C9, decision 0017 Follow). The lanes are 737,280 frames wide in view, so the follow
/// turns the page past 693,043. The window point of each event comes from the page before the press.
extension TimelineFollowTests {
    /// The lanes with no snap, the playhead at `playhead`, and the first tick there.
    func pressLanes(playhead: Frames = 0) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        app.snaps = false
        let (model, studio, window, view) = try await lanes()
        await studio.perform(.seek(.frame(playhead)))
        view.tick(playhead: Double(playhead.count), playback: .stopped)
        return (model, studio, window, view)
    }

    /// The seek of an event runs in a task. Waits for it, then ticks at the stopped playhead.
    func seekLands(_ studio: Studio, _ view: TimelineScrollView) async {
        await Task { @MainActor in }.value
        view.tick(playhead: Double(studio.playhead.count), playback: .stopped)
    }

    /// C6. `early`: the tick sees the seek before the mouse-up, else after it. The next seek to 99% of
    /// the view turns the page.
    @Test(arguments: [true, false]) func aRulerPressAtTheEdgeKeepsThePage(early: Bool) async throws {
        let (model, studio, window, view) = try await pressLanes()
        let down = try rulerMouse(.leftMouseDown, 1397, 10, in: view)
        let up = try rulerMouse(.leftMouseUp, 1397, 10, in: view)

        view.ruler.mouseDown(with: down)
        if early { await seekLands(studio, view) }
        view.ruler.mouseUp(with: up)
        await seekLands(studio, view)

        #expect(studio.playhead == 715_264, "the press seeks")
        #expect(view.origin == 0, "the page turned to \(view.origin)")
        #expect(model.timeline.selection == .none, "a click makes no range")
        view.tick(playhead: 729_907, playback: .stopped)
        #expect(abs(view.origin - 648_806) <= 512, "the next seek turns the page: \(view.origin)")
        window.close()
        await model.close()
    }

    /// C7. `early`: a tick sees the seek of the press during the drag, else after the mouse-up and before
    /// the seek to the in point.
    @Test(arguments: [true, false]) func aRulerDragFromTheEdgeSelectsWhereThePointerGoes(early: Bool) async throws {
        let (model, studio, window, view) = try await pressLanes()
        let down = try rulerMouse(.leftMouseDown, 1397, 10, in: view)
        let drag = try rulerMouse(.leftMouseDragged, 720, 10, in: view)
        let up = try rulerMouse(.leftMouseUp, 720, 10, in: view)

        view.ruler.mouseDown(with: down)
        if early { await seekLands(studio, view) } else { await Task { @MainActor in }.value }
        view.ruler.mouseDragged(with: drag)
        view.ruler.mouseUp(with: up)
        if !early { view.tick(playhead: 715_264, playback: .stopped) }
        await seekLands(studio, view)

        #expect(studio.playhead == 368_640, "the mouse-up seeks to the in point")
        let marks = model.timeline.marks
        #expect(marks?.inPoint == 368_640 && marks?.outPoint == 715_264, "\(String(describing: marks))")
        #expect(view.origin == 0, "the page turned to \(view.origin)")
        window.close()
        await model.close()
    }

    /// C6. The first click on a flag at 97% of the view keeps the page, so the second click is on the flag.
    @Test func aDoubleClickOnAFlagAtTheEdgeOpensItsMarkerTab() async throws {
        let (model, studio, window, view) = try await pressLanes()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m", name: "M", position: 715_264, kind: .chapter))
        }
        let clicks = try [1, 2].map { count in
            (
                down: try rulerMouse(.leftMouseDown, 1397, 10, in: view, clicks: count),
                up: try rulerMouse(.leftMouseUp, 1397, 10, in: view, clicks: count)
            )
        }

        for click in clicks {
            view.ruler.mouseDown(with: click.down)
            view.ruler.mouseUp(with: click.up)
            await seekLands(studio, view)
        }

        #expect(studio.playhead == 715_264, "the click seeks to the flag")
        #expect(view.origin == 0, "the page turned to \(view.origin)")
        #expect(model.inspectorTab == .marker && model.timeline.marker == "m", "\(model.inspectorTab)")
        window.close()
        await model.close()
    }

    enum UpSeek: CaseIterable { case triangle, lane, rangeDrag }

    /// C6. The other seeks of a mouse-up, at 97% of the view: the out triangle, the lower part of a clip,
    /// and the in point of a range drag.
    @Test(arguments: UpSeek.allCases) func aSeekOfTheMouseUpAtTheEdgeKeepsThePage(_ seek: UpSeek) async throws {
        let (model, studio, window, view) = try await pressLanes()
        switch seek {
        case .triangle:
            model.timeline.marks = Marks(inPoint: 0, outPoint: 715_264, tracks: ["t1"])
            view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, 1397, 20, in: view))
            view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, 1397, 20, in: view))
        case .lane:
            view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 1397, y: 90), in: view))
            view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 1397, y: 90), in: view))
        case .rangeDrag:
            let drag = try rulerMouse(.leftMouseDragged, 1397, 10, in: view)
            let up = try rulerMouse(.leftMouseUp, 1397, 10, in: view)
            view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, 1430, 10, in: view))
            await seekLands(studio, view)
            view.ruler.mouseDragged(with: drag)
            view.ruler.mouseUp(with: up)
        }
        await seekLands(studio, view)

        #expect(studio.playhead == 715_264, "the mouse-up seeks")
        #expect(view.origin == 0, "the page turned to \(view.origin)")
        window.close()
        await model.close()
    }

    /// C9, a control: the box of this flag is in the view, and its frame is 2 pt before the view.
    @Test func aClickThatSeeksOutOfTheViewTurnsThePage() async throws {
        let (model, studio, window, view) = try await pressLanes()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m", name: "M", position: 510_976, kind: .marker))
        }
        view.scroll(toFrame: 512_000)
        try #require(view.origin == 512_000)

        view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, 1001, 10, in: view))
        view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, 1001, 10, in: view))
        await seekLands(studio, view)

        #expect(studio.playhead == 510_976, "the click seeks to the flag")
        #expect(abs(view.origin - 429_875) <= 512, "the page shows the playhead: \(view.origin)")
        window.close()
        await model.close()
    }

    /// C6. The lanes scroll during the drag, as the autoscroll does. At the mouse-up the playhead is
    /// out of the view, at the start of the range, and the page of the range end stays.
    @Test func aLongRulerDragFromTheEdgeKeepsThePageOfItsEnd() async throws {
        let (model, studio, window, view) = try await pressLanes()
        let down = try rulerMouse(.leftMouseDown, 1397, 10, in: view)
        let drag = try rulerMouse(.leftMouseDragged, 1430, 10, in: view)
        let up = try rulerMouse(.leftMouseUp, 1430, 10, in: view)

        view.ruler.mouseDown(with: down)
        await seekLands(studio, view)
        view.ruler.mouseDragged(with: drag)
        view.scroll(toFrame: 1_024_000)
        view.ruler.mouseUp(with: up)
        await seekLands(studio, view)
        await seekLands(studio, view)

        #expect(model.timeline.marks?.outPoint == 1_756_160, "the range goes to the pointer")
        #expect(studio.playhead == 715_264, "the playhead is at the in point")
        #expect(abs(view.origin - 1_024_000) <= 512, "the page turned to \(view.origin)")
        window.close()
        await model.close()
    }

    /// C8, and C9 in play: the page turns at the first tick after the mouse-up.
    @Test func aClipPressInPlayKeepsTheClipAndThePage() async throws {
        let (model, studio, window, view) = try await pressLanes()
        view.tick(playhead: 0, playback: Self.forward)
        let down = try mouse(.leftMouseDown, NSPoint(x: 300, y: 10), in: view)
        let up = try mouse(.leftMouseUp, NSPoint(x: 300, y: 10), in: view)

        view.lanes.mouseDown(with: down)
        view.tick(playhead: 700_416, playback: Self.forward)
        #expect(view.origin == 0, "the page turned during the press: \(view.origin)")
        view.lanes.mouseUp(with: up)

        #expect(studio.session.clip("c1")?.clip.start == 0 && !studio.canUndo, "a click moves no clip")
        #expect(model.timeline.selection == .clips(ClipSet("c1")))
        view.tick(playhead: 701_216, playback: Self.forward)
        #expect(abs(view.origin - 620_115) <= 512, "the page turns after the mouse-up: \(view.origin)")
        window.close()
        await model.close()
    }

    /// C9. An agent can seek during a drag. The page waits for the mouse-up, then shows the playhead.
    @Test func aSeekOutOfTheViewDuringADragTurnsThePageAtTheMouseUp() async throws {
        let (model, studio, window, view) = try await pressLanes()
        let down = try mouse(.leftMouseDown, NSPoint(x: 300, y: 10), in: view)
        let drag = try mouse(.leftMouseDragged, NSPoint(x: 340, y: 10), in: view)
        let up = try mouse(.leftMouseUp, NSPoint(x: 340, y: 10), in: view)

        view.lanes.mouseDown(with: down)
        view.lanes.mouseDragged(with: drag)
        view.tick(playhead: 2_000_000, playback: .stopped)
        view.tick(playhead: 2_000_000, playback: .stopped)
        #expect(view.origin == 0, "the page turned during the drag: \(view.origin)")
        view.lanes.mouseUp(with: up)

        #expect(studio.session.clip("c1")?.clip.start == 20_480, "the drop is 40 pt after the press")
        view.tick(playhead: 2_000_000, playback: .stopped)
        #expect(abs(view.origin - 1_918_899) <= 512, "the page turns after the mouse-up: \(view.origin)")
        window.close()
        await model.close()
    }

    /// C9. The play stops at 95% of the view during the press: the playhead is in view, so the page stays.
    @Test func aPlayThatStopsInTheViewDuringAPressKeepsThePage() async throws {
        let (model, _, window, view) = try await pressLanes()
        view.tick(playhead: 0, playback: Self.forward)

        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 300, y: 10), in: view))
        view.tick(playhead: 700_416, playback: Self.forward)
        view.tick(playhead: 700_416, playback: .stopped)
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 300, y: 10), in: view))
        view.tick(playhead: 700_416, playback: .stopped)

        #expect(view.origin == 0, "the page turned to \(view.origin)")
        window.close()
        await model.close()
    }

    /// C9, a control: with no press before it, a seek inside the view past 94% turns the page.
    @Test func nextMarkerToTheEdgeOfTheViewTurnsThePage() async throws {
        let (model, studio, window, view) = try await pressLanes()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m", name: "M", position: 729_907, kind: .marker))
        }

        model.run(.nextMarker)
        await seekLands(studio, view)

        #expect(studio.playhead == 729_907)
        #expect(abs(view.origin - 648_806) <= 512, "\(view.origin)")
        window.close()
        await model.close()
    }

    /// C9, a control: a click seeks nothing here, so the user keeps the page that they scrolled to.
    @Test func aClipClickWithThePlayheadOutOfTheViewKeepsThePage() async throws {
        let (model, studio, window, view) = try await pressLanes(playhead: 2_000_000)
        try #require(view.origin == 0, "the first tick turns no page")

        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 300, y: 10), in: view))
        await seekLands(studio, view)
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 300, y: 10), in: view))
        await seekLands(studio, view)

        #expect(model.timeline.selection == .clips(ClipSet("c1")), "the click reached the lanes")
        #expect(view.origin == 0, "the page turned to \(view.origin)")
        window.close()
        await model.close()
    }
}
