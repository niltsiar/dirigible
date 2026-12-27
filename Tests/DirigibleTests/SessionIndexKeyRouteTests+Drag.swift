import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The index handle, as the inspector handle has it (`InspectorTests+Width.swift`): the guide at
/// the left edge, the double-click, the AX step, a lost mouse-up, and the room beside the inspector.
extension SessionIndexKeyRouteTests {
    func indexHandle(_ window: NSWindow) throws -> PaneHandleView { try paneHandle(.leading, in: window) }

    @Test func aDragMovesTheGuideAtTheLeftEdge() async throws {
        let (model, _, window) = try await windows.open()
        await paneSize(window, to: 1180)
        let view = try indexHandle(window)
        let x = Double(view.convert(view.bounds, to: nil).midX)
        view.mouseDown(with: try paneMouse(.leftMouseDown, x, window))
        #expect(model.leadingPane.resize.guide.superlayer == nil, "the guide shows at the first drag, not at the down")
        for dx in [20.0, 60, 100, -40] {
            view.mouseDragged(with: try paneMouse(.leftMouseDragged, x + dx, window))
            let guide = model.leadingPane.resize.guide
            #expect(guide.superlayer != nil && guide.superlayer === window.contentView?.layer, "dx \(dx): no guide")
            let target = min(400, max(240, 240 + dx))
            #expect(abs(Double(guide.frame.minX) - target) <= 0.5, "dx \(dx): guide at \(guide.frame)")
            #expect(model.leadingPane.width == .standard, "dx \(dx): the pane keeps 240 pt")
        }
        view.mouseUp(with: try paneMouse(.leftMouseUp, x - 40, window))
        #expect(model.leadingPane.resize.guide.superlayer == nil, "the up removes the guide")
        await model.close()
    }
}
