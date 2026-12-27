import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The inspector handle (run ui-polish-chrome criteria C10 to C14): the drag, the clamp, the
/// preference, the window minimum, the double-click and Esc, and the AX splitter.
extension InspectorTests {
    func handle(_ window: NSWindow) throws -> PaneHandleView { try paneHandle(.trailing, in: window) }

    /// One drag of the handle from its middle by `dx` window points (minus is wider).
    func drag(_ window: NSWindow, by dx: Double, up: Bool = true) throws {
        try dragPaneHandle(.trailing, in: window, by: dx, up: up)
    }

    // MARK: C10

    /// C10: a drag sets the width, clamped to 240...400 pt and to the content width - 720 pt; the
    /// lanes and the pane give the content width.
    @Test func theInspectorWidthStaysIn240To400() async throws {
        let (model, _, window, _) = try await open(try await package())
        await paneSize(window, to: 1180)
        for (request, expected) in [(239.0, 240.0), (240, 240), (300, 300), (400, 400), (401, 400), (100, 240)] {
            try drag(window, by: model.inspectorWidth.points - request)
            #expect(model.inspectorWidth.points == expected, "request \(request): \(model.inspectorWidth.points)")
            await until("the lanes give the pane its width") { layout(window) + expected == 1180 }
        }
        // A narrow window: the pane takes only the room, and the window keeps its width.
        model.inspectorWidth = .standard
        await paneSize(window, to: 1000)
        try drag(window, by: 270 - 400)
        #expect(model.inspectorWidth.points == 280, "the room of a 1000 pt window: \(model.inspectorWidth.points)")
        try await Task.sleep(for: .milliseconds(100))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.contentLayoutRect.width == 1000, "the window keeps its width: \(window.contentLayoutRect.width)")
        await model.close()
    }

    // MARK: C11

    /// C11: a new window takes the stored width, clamped; a drag event saves nothing and the
    /// mouse-up saves a changed width.
    @Test func aNewWindowTakesTheStoredWidth() async throws {
        for (index, (stored, expected))
            in ([(nil, 270.0), (320.0, 320), (1000.0, 400), (-5.0, 240), ("320", 270)]
            as [(Any?, Double)]).enumerated()
        {
            defaults.set(stored, forKey: InspectorWidth.defaultsKey)
            let (model, _, _, _) = try await open(try await package("s\(index)"), shown: false)
            #expect(model.inspectorWidth.points == expected, "stored \(String(describing: stored))")
            await model.close()
        }
        defaults.removeObject(forKey: InspectorWidth.defaultsKey)
        let (model, _, window, _) = try await open(try await package("save"))
        await paneSize(window, to: 1180)
        try drag(window, by: -30, up: false)
        #expect(model.inspectorResize.preview?.points == 300 && model.inspectorWidth == .standard)
        #expect(defaults.object(forKey: InspectorWidth.defaultsKey) == nil, "a drag event saves nothing")
        try handle(window).mouseUp(with: try paneMouse(.leftMouseUp, 0, window))
        #expect(model.inspectorWidth.points == 300 && model.inspectorResize.preview == nil, "the up sets the width")
        #expect(defaults.object(forKey: InspectorWidth.defaultsKey) as? Double == 300, "the up saves")
        await model.close()
    }

    // MARK: C12

    /// C12: the window minimum is 720 pt plus the width; a show widens a narrow window to it.
    @Test func showingAWidePaneWidensANarrowWindow() async throws {
        defaults.set(400.0, forKey: InspectorWidth.defaultsKey)
        let (model, _, window, _) = try await open(try await package(), shown: false)
        window.setContentSize(NSSize(width: 500, height: 600))
        await until("the window takes its minimum") { window.contentLayoutRect.width == 720 }
        model.toggleInspector()
        #expect(Double(window.contentLayoutRect.width) == 1120, "\(window.contentLayoutRect.width)")
        await model.close()
    }

    // MARK: C10 double-click and Esc

    /// The header drag of 0023 for the inspector: Esc gives the start width and saves nothing; a
    /// double-click gives 270 pt and saves it.
    @Test func aDoubleClickAndEscGiveTheStandardAndTheStartWidth() async throws {
        let (model, _, window, view) = try await open(try await package())
        await paneSize(window, to: 1180)
        try drag(window, by: -100, up: false)
        #expect(model.inspectorResize.preview?.points == 370)
        #expect(window.firstResponder === view.lanes, "Esc goes to the window from the lanes")
        window.cancelOperation(nil)
        #expect(model.inspectorWidth.points == 270, "Esc gives the start width")
        #expect(
            model.inspectorResize.preview == nil && model.inspectorResize.guide.superlayer == nil,
            "Esc removes the guide")
        #expect(defaults.object(forKey: InspectorWidth.defaultsKey) == nil, "Esc saves nothing")
        #expect(!model.inspectorResize.drag.isActive)

        try drag(window, by: -60)
        #expect(model.inspectorWidth.points == 330)
        let handle = try handle(window)
        let x = Double(handle.convert(handle.bounds, to: nil).midX)
        handle.mouseDown(with: try paneMouse(.leftMouseDown, x, window, clicks: 2))
        #expect(model.inspectorWidth.points == 270, "a double-click gives 270 pt")
        #expect(defaults.object(forKey: InspectorWidth.defaultsKey) as? Double == 270, "and saves it")
        await model.close()
    }
}
