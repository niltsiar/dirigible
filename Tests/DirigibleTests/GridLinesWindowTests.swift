import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Snap-to-grid run C11: the grid lines of the lanes. The lanes are at 512 frames per point and
/// 100 pt lanes (`standaloneLanes`), rate 48,000, so a line is every 93.75 pt (48,000 frames). The
/// session is 60 s long, so the lanes are wider than the 1440 pt in view.
@Suite(.serialized) @MainActor struct GridLinesWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func lanes() async throws -> (SessionWindow, NSWindow, TimelineScrollView) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 60), app: app)
        let (window, view) = standaloneLanes(model, studio)
        model.timelineView = view
        return (model, window, view)
    }

    /// The document x of each line that the grid shows in `view` with no help of the layer.
    func expected(_ view: TimelineScrollView) -> [Double] {
        let scale = view.lanes.inputs?.scale ?? TimelineScale(framesPerPoint: 512)
        let (first, last) = (Int(view.shown.minX * scale.framesPerPoint), Int(view.shown.maxX * scale.framesPerPoint))
        return TimeGrid(scale: scale, rate: 48_000).lines(in: Frames(first)...Frames(last)).map {
            Double($0.count) / scale.framesPerPoint
        }
    }

    /// A toggle shows the lines in each session window, and a second toggle hides them, with no
    /// event in the second window. A toggle draws no lane rect.
    @Test func aToggleShowsTheLinesInEachWindow() async throws {
        let second = try TemporaryFolder()
        let firstPackage = try await timelinePackage(in: folder.url, tracks: 2, seconds: 60)
        let secondPackage = try await timelinePackage(in: second.url, tracks: 2, seconds: 60)
        let first = await app.open(firstPackage)
        let other = await app.open(secondPackage)
        let firstStudio = try #require(await first.opened() ? first.studio : nil)
        let otherStudio = try #require(await other.opened() ? other.studio : nil)
        let (firstWindow, firstView) = standaloneLanes(first, firstStudio)
        let (otherWindow, otherView) = standaloneLanes(other, otherStudio)
        (first.timelineView, other.timelineView) = (firstView, otherView)
        app.key = first
        let draws = (firstView.lanes.draws, otherView.lanes.draws)
        app.toggleGrid(event: nil, in: nil)
        drawNow(firstWindow)
        drawNow(otherWindow)
        #expect(!firstView.lanes.grid.isHidden && !otherView.lanes.grid.isHidden, "both windows show the lines")
        #expect(otherView.lanes.grid.lineXs == expected(otherView) && !otherView.lanes.grid.lineXs.isEmpty)
        #expect(firstView.lanes.draws == draws.0 && otherView.lanes.draws == draws.1, "no lane draw at a toggle")
        app.toggleGrid(event: nil, in: nil)
        #expect(firstView.lanes.grid.isHidden && otherView.lanes.grid.isHidden, "both windows hide the lines")
        for window in app.windows.values { await window.close() }
    }
}
