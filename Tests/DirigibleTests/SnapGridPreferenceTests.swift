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
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    func event(_ type: NSEvent.EventType, _ x: Double, in view: TimelineScrollView) throws {
        try laneMouse(type, x, 10, in: view)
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
