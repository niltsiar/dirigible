import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Snap run criteria C7 to C9 in a window: the lanes at 512 frames per point and 100 pt lanes
/// (`standaloneLanes`). c1 is x 0 to 1875 pt on lane 0 (move zone y 0 to 66 pt), and the playhead
/// is at x 300 (frame 153,600). A drag from x 100 to x 397 puts the start of c1 3 pt from the
/// playhead, so it snaps to x 300.
@Suite(.serialized) @MainActor struct SnapWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    static let target = Frames(153_600)
    static let raw = Frames(297 * 512)

    init() throws { folder = try TemporaryFolder() }

    /// Marker m1 at x 200 (frame 102,400) for the flag drags of the ruler.
    static let flag = Marker(id: "m1", name: "Intro", position: 102_400, kind: .marker)

    func lanes(markers: [Marker] = []) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        for marker in markers {
            try studio.edit(ripple: false) { s throws(SessionError) in try s.setMarker(marker) }
        }
        let (window, view) = standaloneLanes(model, studio)
        await studio.perform(.seek(.frame(Self.target)))
        await Task { @MainActor in }.value
        return (model, studio, window, view)
    }

    func event(_ type: NSEvent.EventType, _ x: Double, in view: TimelineScrollView, _ flags: NSEvent.ModifierFlags = [])
        throws
    {
        try laneMouse(type, x, 10, in: view, flags: flags)
    }

    func flags(_ flags: NSEvent.ModifierFlags, in view: TimelineScrollView, _ window: NSWindow) throws {
        view.lanes.flagsChanged(
            with: try #require(
                NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 55)))
    }

    func start(_ view: TimelineScrollView) -> Frames? { view.lanes.inputs?.session.clip("c1")?.clip.start }

    func ruler(_ type: NSEvent.EventType, _ x: Double, in view: TimelineScrollView, _ flags: NSEvent.ModifierFlags = [])
        throws
    {
        let made = try rulerMouse(type, x, 10, in: view, flags: flags)
        switch type {
        case .leftMouseDown: view.ruler.mouseDown(with: made)
        case .leftMouseDragged: view.ruler.mouseDragged(with: made)
        default: view.ruler.mouseUp(with: made)
        }
    }

    /// C7 (d), plan gate 1: Command at the mouse-down on a clip is a range drag; it does not snap
    /// while Command is held and snaps after a Command release.
    @Test func aCommandRangeDragSnapsAfterRelease() async throws {
        let (model, _, _, view) = try await lanes()
        // The pointer end at x 302 is 2 pt from the playhead.
        try event(.leftMouseDown, 100, in: view, .command)
        try event(.leftMouseDragged, 302, in: view, .command)
        #expect(model.timeline.selection.marks?.outPoint == Frames(302 * 512) && start(view) == 0)
        try event(.leftMouseDragged, 302, in: view)
        #expect(model.timeline.selection.marks?.outPoint == Self.target)
        try event(.leftMouseUp, 302, in: view)
        await model.close()
    }

    /// Plan gate item 3: N during a drag sends the drag again, so the clip and the guide take the
    /// new state with no mouse move.
    @Test func nDuringADragResendsTheDrag() async throws {
        // The fixture window is not a session window, so the key path is nil.
        let (model, _, _, view) = try await lanes()
        model.timelineView = view
        app.key = model
        try event(.leftMouseDown, 100, in: view)
        try event(.leftMouseDragged, 397, in: view)
        #expect(start(view) == Self.target)
        app.toggleSnap(event: nil, in: nil)
        #expect(!app.snaps && start(view) == Self.raw && view.lanes.guide.isHidden, "snap off at once")
        app.toggleSnap(event: nil, in: nil)
        #expect(app.snaps && start(view) == Self.target && !view.lanes.guide.isHidden, "snap on at once")
        try event(.leftMouseUp, 397, in: view)
        await model.close()
    }
}
