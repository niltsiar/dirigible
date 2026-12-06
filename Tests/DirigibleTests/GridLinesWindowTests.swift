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

    @Test func gridOnShowsTheLinesOfTheShownRect() async throws {
        let (model, _, view) = try await lanes()
        let grid = view.lanes.grid
        #expect(grid.isHidden && grid.lineXs.isEmpty, "no stored value: no line")
        app.showsGrid = true
        view.lanes.updateGridLines()
        #expect(!grid.isHidden)
        #expect(grid.lineXs.prefix(3) == [0, 93.75, 187.5] && grid.lineXs == expected(view))
        #expect(
            grid.frame.height == view.lanes.frame.height && grid.path?.boundingBox.height == view.lanes.frame.height)
        let (first, last) = (try #require(grid.lineXs.first), try #require(grid.lineXs.last))
        let span = try #require(grid.path?.boundingBox.width)
        #expect(abs(span - (last - first + 1)) < 0.001, "each line is 1 pt wide")
        #expect(grid.zPosition > 0 && grid.zPosition < view.lanes.playhead.zPosition, "under the playhead")
        #expect(view.lanes.layer?.sublayers?.contains(grid) == true)
        app.showsGrid = false
        view.lanes.updateGridLines()
        #expect(grid.isHidden && grid.lineXs.isEmpty)
        await model.close()
    }

    /// The lines show the grid, not the snap: snap off and Command held keep them.
    @Test func snapOffAndCommandKeepTheLines() async throws {
        let (model, window, view) = try await lanes()
        app.showsGrid = true
        view.lanes.updateGridLines()
        app.snaps = false
        view.lanes.updateGridLines()
        #expect(!view.lanes.grid.isHidden, "snap off")
        view.lanes.flagsChanged(
            with: try #require(
                NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 55)))
        #expect(view.lanes.commandHeld)
        view.lanes.updateGridLines()
        #expect(!view.lanes.grid.isHidden && !view.lanes.grid.lineXs.isEmpty, "Command held")
        await model.close()
    }

    /// A zoom that changes the step changes the lines: at 1,024 frames per point the step is 2 s,
    /// and the lines are the same x at 96,000 frames.
    @Test func aZoomThatChangesTheStepChangesTheLines() async throws {
        let (model, _, view) = try await lanes()
        app.showsGrid = true
        let studio = try #require(model.studio)
        var inputs = laneInputs(model, studio)
        inputs.scale = TimelineScale(framesPerPoint: 1_024)
        view.update(inputs)
        view.lanes.updateGridLines()
        #expect(view.lanes.grid.lineXs == expected(view))
        #expect(view.lanes.grid.lineXs.prefix(3) == [0, 93.75, 187.5], "2 s at 1,024 frames per point")
        inputs.scale = TimelineScale(framesPerPoint: 50)
        view.update(inputs)
        view.lanes.updateGridLines()
        #expect(view.lanes.grid.lineXs == expected(view) && view.lanes.grid.lineXs.prefix(2) == [0, 96])
        await model.close()
    }

    /// A scroll moves the lines to the lines of the new shown rect, with no lane draw. Control: the
    /// placement at the redraw only leaves the old lines here.
    @Test func aScrollMovesTheLinesWithNoDraw() async throws {
        let (model, window, view) = try await lanes()
        app.showsGrid = true
        view.lanes.updateGridLines()
        drawNow(window)
        let (draws, before) = (view.lanes.draws, view.lanes.grid.lineXs)
        view.scroll(toFrame: 243_200)
        #expect(view.lanes.draws == draws, "no draw yet")
        #expect(view.lanes.grid.lineXs != before && view.lanes.grid.lineXs == expected(view))
        #expect(view.lanes.grid.lineXs.first == 562.5, "line 6 is the first at or after x 475")
        #expect(view.lanes.grid.frame.minX == view.shown.minX)
        await model.close()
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

    /// A line is a core strip and an edge strip on its right. Light: a core of black at 35 % and an
    /// edge of white at 50 %. Dark Mode: a core of white at 30 % and an edge of black at 50 %.
    @Test func theLightAndTheDarkColor() async throws {
        let (model, _, view) = try await lanes()
        let grid = view.lanes.grid
        func colors() -> [[CGFloat]?] {
            let edge = grid.sublayers?.compactMap { $0 as? CAShapeLayer }.first
            return [grid.fillColor?.components, edge?.fillColor?.components]
        }
        app.showsGrid = true
        view.lanes.updateGridLines()
        #expect(colors() == [[0, 0.35], [1, 0.5]], "light")
        view.lanes.palette = .dark(accent: 0xFF00_7AFF)
        #expect(colors() == [[1, 0.3], [0, 0.5]], "Dark Mode")
        view.lanes.palette = .light
        #expect(colors() == [[0, 0.35], [1, 0.5]], "light again")
        await model.close()
    }
}
