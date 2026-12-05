import AppKit
import DirigibleCore
import DirigibleTimeline
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Snap-to-grid run C10: View > Grid, its preference, its one writer, and the drag resend. The
/// lanes are at 512 frames per point and 100 pt lanes (`standaloneLanes`), rate 48,000: a grid line
/// is every 1,000 ms, which is 93.75 pt.
@Suite(.serialized) @MainActor struct SnapGridPreferenceTests {
    let name = "SnapGridPreferenceTests-\(UUID().uuidString)"
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    /// The shipped value: no stored value means the grid is off and snap is on.
    @Test func noStoredValueMeansGridOff() throws {
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let app = AppDelegate(recordings: nil, defaults: defaults)
        #expect(!app.showsGrid && app.snaps && defaults.object(forKey: "timeline.grid") == nil)
        #expect(!AppDelegate(recordings: nil).showsGrid, "no defaults: off")
    }

    /// One case for each start state: the toggle flips the grid, never snap, and a new launch and
    /// a second delegate on the same defaults read the stored value.
    @Test(arguments: [(true, false), (false, false), (true, true), (false, true)])
    func aToggleFlipsTheGridAndNeverSnap(snap: Bool, grid: Bool) throws {
        let defaults = try #require(UserDefaults(suiteName: name + "-\(snap)-\(grid)"))
        defer { defaults.removePersistentDomain(forName: name + "-\(snap)-\(grid)") }
        let app = AppDelegate(recordings: nil, defaults: defaults)
        (app.snaps, app.showsGrid) = (snap, grid)
        app.toggleGrid(event: nil, in: nil)
        #expect(app.showsGrid == !grid && app.snaps == snap)
        #expect(defaults.object(forKey: "timeline.grid") as? Bool == !grid)
        let other = AppDelegate(recordings: nil, defaults: defaults)
        #expect(other.showsGrid == !grid && other.snaps == snap, "a second delegate reads one value")
    }

    func shiftG(repeating: Bool = false, in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "G", charactersIgnoringModifiers: "g", isARepeat: repeating, keyCode: 5))
    }

    func sessionWindow() -> UndoRoutingWindow {
        UndoRoutingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
    }

    /// With the focus in a field, Shift-G types "G" and toggles nothing. Control: with no text
    /// focus, it toggles.
    @Test(arguments: [true, false])
    func shiftGTypesInAFieldAndTogglesOtherwise(focus: Bool) throws {
        let app = AppDelegate(recordings: nil)
        let window = sessionWindow()
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(focus ? field : nil))
        app.toggleGrid(event: try shiftG(in: window), in: window)
        #expect(field.stringValue == (focus ? "G" : ""))
        #expect(app.showsGrid == !focus)
    }

    /// A held Shift-G toggles once; the key repeats do nothing.
    @Test func aHeldShiftGTogglesOnce() throws {
        let app = AppDelegate(recordings: nil)
        let window = sessionWindow()
        app.toggleGrid(event: try shiftG(in: window), in: window)
        for _ in 0..<3 { app.toggleGrid(event: try shiftG(repeating: true, in: window), in: window) }
        #expect(app.showsGrid)
    }

    func event(_ type: NSEvent.EventType, _ x: Double, in view: TimelineScrollView) throws {
        let made = try mouse(type, NSPoint(x: x, y: 10), in: view)
        switch type {
        case .leftMouseDown: view.lanes.mouseDown(with: made)
        case .leftMouseDragged: view.lanes.mouseDragged(with: made)
        default: view.lanes.mouseUp(with: made)
        }
    }

    /// A toggle during a drag sends the drag again, so the clip takes the grid line with no mouse
    /// move. The pointer is 3 pt before line 4 (x 375): the raw start is x 372.
    @Test func aToggleDuringADragResendsTheDrag() async throws {
        let app = AppDelegate(recordings: nil)
        let (model, _) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        let studio = try #require(model.studio)
        let (_, view) = standaloneLanes(model, studio)
        model.timelineView = view
        app.key = model
        let line = TimeGrid(scale: try #require(view.lanes.inputs).scale, rate: 48_000).lines(in: 0...200_000)[4]
        #expect(line == 192_000, "four lines of 48,000 frames")
        try event(.leftMouseDown, 100, in: view)
        try event(.leftMouseDragged, 472, in: view)
        let start = { view.lanes.inputs?.session.clip("c1")?.clip.start }
        #expect(start() == Frames(372 * 512), "grid off: the raw start")
        app.toggleGrid(event: nil, in: nil)
        #expect(app.showsGrid && start() == line && !view.lanes.guide.isHidden, "grid on at once")
        app.toggleGrid(event: nil, in: nil)
        #expect(!app.showsGrid && start() == Frames(372 * 512) && view.lanes.guide.isHidden, "grid off at once")
        try event(.leftMouseUp, 472, in: view)
        await model.close()
    }
}
