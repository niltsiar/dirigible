import AppKit
import Testing

@testable import DirigibleApp

/// Resizes `window` to `width` by 600 pt and waits until the content has that width.
@MainActor func paneSize(_ window: NSWindow, to width: Double) async {
    window.setContentSize(NSSize(width: width, height: 600))
    await until("the window takes \(width) pt") {
        window.contentView?.layoutSubtreeIfNeeded()
        return window.contentLayoutRect.width == width
    }
}

/// The pane handle with `edge` in `window`, after a layout.
@MainActor func paneHandle(_ edge: PaneEdge, in window: NSWindow) throws -> PaneHandleView {
    func find(_ view: NSView) -> PaneHandleView? {
        if let handle = view as? PaneHandleView, handle.edge == edge { return handle }
        return view.subviews.lazy.compactMap(find).first
    }
    window.contentView?.layoutSubtreeIfNeeded()
    return try #require(window.contentView.flatMap(find), "no \(edge) pane handle")
}

/// A mouse event of a pane handle at window x `x`, at the middle height of the content.
@MainActor func paneMouse(_ type: NSEvent.EventType, _ x: Double, _ window: NSWindow, clicks: Int = 1) throws
    -> NSEvent
{
    try #require(
        NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: window.contentLayoutRect.midY), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
}

/// One drag of the pane handle with `edge` from its middle by `dx` window points.
@MainActor func dragPaneHandle(_ edge: PaneEdge, in window: NSWindow, by dx: Double, up: Bool) throws {
    let view = try paneHandle(edge, in: window)
    let x = Double(view.convert(view.bounds, to: nil).midX)
    view.mouseDown(with: try paneMouse(.leftMouseDown, x, window))
    view.mouseDragged(with: try paneMouse(.leftMouseDragged, x + dx, window))
    if up { view.mouseUp(with: try paneMouse(.leftMouseUp, x + dx, window)) }
}
