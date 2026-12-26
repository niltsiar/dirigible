import AppKit
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The window point of box `index` of header row `row`: 0 arm, 1 Monitor, 2 M, 3 S.
@MainActor func headerBoxPoint(_ index: Int, row: Int, in view: TimelineScrollView) throws -> NSPoint {
    let rows = try headerBoxRows(in: view)
    try #require(rows.count > row && rows[row].count > index, "box \(index) in row \(row): \(rows)")
    let frame = rows[row][index]
    return NSPoint(x: frame.midX, y: frame.midY)
}

/// The window frames of the arm, Monitor, M, and S boxes, grouped by row, top row first, left to right.
@MainActor func headerBoxRows(in view: TimelineScrollView) throws -> [[NSRect]] {
    let window = try #require(view.window)
    window.contentView?.layoutSubtreeIfNeeded()
    drawNow(window)
    return Dictionary(grouping: headerFlagBoxes(under: view.headers.host, in: nil)) { $0.midY.rounded() }
        .sorted { $0.key > $1.key }.map { $0.value.sorted { $0.minX < $1.minX } }
}

/// The arm, Monitor, M, and S boxes under `host`, in the coordinates of `root` (nil: the window).
/// The boxes are SwiftUI shapes with hit views of 18 x 18 pt, as the `FX` box, which is left out.
@MainActor func headerFlagBoxes(under host: NSView, in root: NSView?) -> [NSRect] {
    let fx = headerFXBoxes(under: host, in: root)
    return viewFrames("ShapeHitTesting", under: host, in: root).filter { box in
        box.size == NSSize(width: 18, height: 18) && !fx.contains { $0.intersects(box) }
    }
}

/// The `FX` box of each header row under `host`. SwiftUI gives each box of a row a focus ring view of its
/// size, on and off, and `FX` is the last box of the row.
@MainActor func headerFXBoxes(under host: NSView, in root: NSView?) -> [NSRect] {
    Dictionary(grouping: viewFrames("FocusRingView", under: host, in: root)) { $0.midY.rounded() }
        .values.compactMap { row in row.max { $0.minX < $1.minX } }
}

/// The frames of the views under `view` that have `name` in the name of their type, in the
/// coordinates of `root` (nil: the window).
@MainActor func viewFrames(_ name: String, under view: NSView, in root: NSView?) -> [NSRect] {
    let found = String(describing: type(of: view)).contains(name) ? [view.convert(view.bounds, to: root)] : []
    return found + view.subviews.flatMap { viewFrames(name, under: $0, in: root) }
}

/// A click at `point` of `window`: the down and the up go to the hit view of the frame view, as
/// `NSWindow.sendEvent` sends them in a key window.
@MainActor func clickPoint(_ point: NSPoint, in window: NSWindow, flags: NSEvent.ModifierFlags = []) throws {
    drawNow(window)
    let hit = try #require(window.contentView?.superview?.hitTest(point))
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
    }
    drawNow(window)
}
