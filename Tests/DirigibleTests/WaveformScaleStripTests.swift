import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The dB scale strip at the trailing edge of the track headers: 20 pt beside each lane, inside the
/// vertical ruler, so the header rows keep their width.
@Suite(.serialized) @MainActor struct WaveformScaleStripTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// A standalone window of 1440 pt of lanes plus the header `width` and the strip, with the lanes
    /// of a 2-track package of 60 s at `laneHeight` points.
    func standalone(width: HeaderWidth = .standard, laneHeight: Double = 100, range: WaveformRange = .db60)
        async throws -> (NSWindow, TimelineScrollView, SessionWindow)
    {
        let package = folder.url.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: package, tracks: 2, seconds: 60), app: app)
        let window = NSWindow(
            contentRect: NSRect(
                x: 0, y: 0, width: 1440 + width.points + WaveformScaleStrip.width + scrollerWidth,
                height: 400 + scrollerWidth),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let view = TimelineScrollView(model: model, studio: studio, headerWidth: width)
        view.frame = try #require(window.contentView).bounds
        window.contentView?.addSubview(view)
        var inputs = laneInputs(model, studio)
        inputs.laneHeight = laneHeight
        inputs.range = range
        view.update(inputs)
        view.update(inputs)
        drawNow(window)
        return (window, view, model)
    }

    /// A mouse event at the ruler x `x` of the header column, at the middle height. A mouse-down
    /// goes to the hit view of the frame view, as the window does: `down` returns that view.
    func event(
        _ type: NSEvent.EventType, _ x: Double, _ view: TimelineScrollView, clicks: Int = 1,
        flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        let window = try #require(view.window)
        let location = view.headers.convert(NSPoint(x: x, y: view.headers.bounds.midY), to: nil)
        return try #require(
            NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    }

    func hit(_ x: Double, _ view: TimelineScrollView) throws -> NSView? {
        let window = try #require(view.window)
        drawNow(window)
        return window.contentView?.superview?.hitTest(try event(.leftMouseDown, x, view).locationInWindow)
    }

    /// A right-click and a Control-click at x `columnWidth - 3`, under the handle, give the menu of the
    /// ranges, and the handle starts no width drag. A plain press there starts the drag.
    @Test func aRightClickOnTheHandleOpensTheRangeMenu() async throws {
        let (window, view, model) = try await standalone()
        defer { withExtendedLifetime(model) {} }
        let headers = view.headers
        let x = headers.columnWidth - 3
        try #require(try hit(x, view) === headers.handle, "the handle covers the trailing 6 pt of the strip")
        let menu = try #require(headers.handle.menu(for: try event(.rightMouseDown, x, view)), "a right-click")
        #expect(menu.items.filter { !$0.isSeparatorItem }.count == WaveformRange.allCases.count + 1)

        var shown: [NSMenu] = []
        headers.strip.present = { menu, _, _ in shown.append(menu) }
        headers.handle.mouseDown(with: try event(.leftMouseDown, x, view, flags: .control))
        headers.handle.mouseDragged(with: try event(.leftMouseDragged, x + 60, view))
        headers.handle.mouseUp(with: try event(.leftMouseUp, x + 60, view))
        #expect(shown.count == 1, "a Control-click shows the menu once")
        #expect(headers.width.points == 340, "a Control-click starts no width drag")

        headers.handle.mouseDown(with: try event(.leftMouseDown, x, view))
        headers.handle.mouseDragged(with: try event(.leftMouseDragged, x + 60, view))
        headers.handle.mouseUp(with: try event(.leftMouseUp, x + 60, view))
        #expect(headers.width.points == 400, "a plain press there drags the width")
        _ = window
    }
}
