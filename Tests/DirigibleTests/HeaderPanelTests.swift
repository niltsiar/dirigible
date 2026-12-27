import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 1b criteria H3 and H5: the handle at the trailing edge of the track headers sets the header
/// width live, Esc restores the start width, a double-click sets 340 pt, and VoiceOver reads a
/// splitter with the width. The events go to the hit view of the frame view (learning c555674).
@Suite(.serialized) @MainActor struct HeaderPanelTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// A standalone window of 1440 pt of lanes plus the header `width`, with the lanes of a
    /// 2-track package of 60 s at 512 frames per point.
    func standalone(width: HeaderWidth) async throws -> (NSWindow, TimelineScrollView, SessionWindow) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 60), app: app)
        let window = NSWindow(
            contentRect: NSRect(
                x: 0, y: 0, width: 1440 + width.points + WaveformScaleStrip.width + scrollerWidth,
                height: 400 + scrollerWidth),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = TimelineScrollView(model: model, studio: studio, headerWidth: width)
        view.frame = try #require(window.contentView).bounds
        window.contentView?.addSubview(view)
        view.update(laneInputs(model, studio))
        // The first update fits the session; the tests use 512 frames per point (5,625 pt of lanes).
        view.update(laneInputs(model, studio))
        drawNow(window)
        return (window, view, model)
    }

    /// Plan gate 1 item 1: a header drag does not hold the lanes width, so at each event of a
    /// narrowing drag at fit zoom the lanes cover the view (no blank part at the right).
    @Test func aNarrowingDragAtFitZoomCoversTheView() async throws {
        let (window, view, model) = try await standalone(width: HeaderWidth(480))
        let studio = try #require(model.studio)
        // Fit zoom (1440 pt of lanes), and the fit of the bench: the session end + 2% at 2,000
        // frames per point is 1468.8 pt, not whole points.
        for zoom in ["fit", "2000"] {
            if zoom == "fit" {
                view.navigate(.fitSession)
            } else {
                var inputs = laneInputs(model, studio)
                inputs.scale = TimelineScale(framesPerPoint: 2000)
                view.update(inputs)
            }
            drawNow(window)
            try #require(Double(view.headers.ruleThickness) == 500 && view.shown.minX == 0, "\(zoom): \(view.shown)")
            try handle(.leftMouseDown, 497, view)
            // Narrow to 180 pt, then widen back: the lanes grow, then shrink to the session.
            let path =
                Array(stride(from: 460.0, through: 180, by: -20)) + Array(stride(from: 200.0, through: 480, by: 20))
            for width in path {
                try handle(.leftMouseDragged, width + 17, view)
                drawNow(window)
                // The #expect macro compares a CGFloat with a Double as unequal: compare two Doubles.
                #expect(Double(view.headers.ruleThickness) == width + WaveformScaleStrip.width, "live width \(width)")
                #expect(
                    view.lanes.frame.width >= view.shown.maxX,
                    "the lanes cover the view, \(zoom), \(width): \(view.lanes.frame.width) < \(view.shown.maxX)")
            }
            try handle(.leftMouseUp, 497, view)
        }
        window.close()
        await model.close()
    }

    /// Phase 7 (the built app at fit zoom): a narrowing drag keeps the document x at the left of the
    /// lanes, so the lanes move in the window with no scroll, and the time ruler kept its old
    /// drawing: 0:00 at 340 pt over lanes that start at 180 pt. The ruler after the drag must match
    /// a full draw of the ruler. The test reads a window capture: a stale drawing is window pixels.
    @Test(.tags(.goodTest)) func theTimeRulerFollowsTheHeaderWidth() async throws {
        let (window, view, model) = try await standalone(width: .standard)
        window.appearance = NSAppearance(named: .aqua)
        view.navigate(.fitSession)
        window.orderFront(nil)
        drawNow(window)
        try #require(view.shown.minX == 0, "fit zoom: \(view.shown)")
        func rulerPixels() async throws -> [UInt32] {
            let image = try await settledCapture(window)
            let rect = view.ruler.convert(view.ruler.bounds, to: nil)
            return try TimelineRulerTests.pixels(of: rect, image, window)
        }
        let before = try await rulerPixels()
        try handle(.leftMouseDown, 357, view)
        try handle(.leftMouseDragged, 197, view)
        try handle(.leftMouseUp, 197, view)
        let after = try await rulerPixels()
        #expect(Double(view.headers.ruleThickness) == 200 && after != before, "the capture shows the drag")
        view.ruler.needsDisplay = true
        let full = try await rulerPixels()
        let stale = zip(after, full).filter { $0 != $1 }.count
        #expect(stale == 0, "the time ruler follows the header width: \(stale) pixels differ from a full draw")
        window.close()
        await model.close()
    }

    /// Criterion H3: a double-click on the handle sets 340 pt.
    @Test func aDoubleClickSetsTheStandardWidth() async throws {
        let (window, view, model) = try await standalone(width: .standard)
        try handle(.leftMouseDown, 357, view)
        try handle(.leftMouseDragged, 437, view)
        try handle(.leftMouseUp, 437, view)
        try #require(view.headers.width == HeaderWidth(420), "live width")

        try handle(.leftMouseDown, 437, view, clicks: 2)
        try handle(.leftMouseUp, 437, view, clicks: 2)

        #expect(view.headers.width == .standard, "double-click")
        #expect(view.headers.ruleThickness == 360, "double-click")
        window.close()
        await model.close()
    }
}

/// Sends a mouse event at the ruler x `x` of the header handle, at the middle height. A mouse-down goes to the hit
/// view of the frame view, which must be the handle; a drag or an up goes to the handle.
@MainActor func handle(_ type: NSEvent.EventType, _ x: Double, _ view: TimelineScrollView, clicks: Int = 1) throws {
    let window = try #require(view.window)
    // The time ruler covers the top of the header ruler, so the event is at the middle height.
    let location = view.headers.convert(NSPoint(x: x, y: view.headers.bounds.midY), to: nil)
    let event = try #require(
        NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    switch type {
    case .leftMouseDown:
        // A real event comes after the display pass, which lays out the handle.
        drawNow(window)
        let hit = window.contentView?.superview?.hitTest(location)
        try #require(hit === view.headers.handle, "the handle takes the mouse-down at x \(x), not \(hit as Any)")
        view.headers.handle.mouseDown(with: event)
    case .leftMouseDragged: view.headers.handle.mouseDragged(with: event)
    default: view.headers.handle.mouseUp(with: event)
    }
}
