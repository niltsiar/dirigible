import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Snap run C12: one drag event with snap on, on the 2 h fixture of `MouseEventBenchmark` plus 200
/// markers, fits one 60 Hz frame, p95 16 ms or less with -O at 2880 x 1200 px (`make bench
/// FILTER=MouseEventSnapBenchmark`). The event is the gesture step with the snap search, the
/// preview edit, the guide layer, the grid lines (View > Grid, the app view re-places them at each
/// event), and the draw. The paths, each at fit zoom and at the zoom of 60 pt boxes, with the grid
/// off and on: a move, an end-edge trim, a range drag, a group drag of "s" and a clip of lane 0 at
/// 1 h (the 0038 budget covers small groups, not Select All), and a flag drag of a marker on the
/// ruler. The clip "s" is 200 pt wide on lane 1 from x 300 pt. The pointer goes in turn to a point
/// where the moved edge is 2 pt from its target (it snaps) and to a point 15 pt from it, so each
/// event changes the drawing. With the grid off the target is a marker, or the start of "s" for
/// the flag. With the grid on the target is a grid line, and the near point puts the edge on it.
@MainActor struct MouseEventSnapBenchmark {
    enum Path: String, CaseIterable {
        case move, trim, range, group, flag
    }

    /// The fixture with "s" and 200 markers (and the flag at x 100 pt for the flag path), and the frame
    /// of the target that the path snaps to. With the grid on the target is the first grid line in
    /// the reach of the path.
    static func session(_ fixture: Session, _ path: Path, framesPerPoint: Double, grid: Bool) throws -> (
        Session, Frames
    ) {
        var session = fixture
        let frame = { (x: Double) in Frames(Int((x * framesPerPoint).rounded())) }
        let lane = session.tracks[1]
        try session.place(
            Clip(id: "s", file: lane.clips[0].file, start: frame(300), offset: frame(300), length: frame(200)),
            on: lane.id)
        for n in 0..<200 {
            try session.setMarker(
                Marker(
                    id: MarkerID("m\(n)"), name: "M\(n)",
                    position: Frames(n * MouseEventBenchmark.frames / 200 + 9_000),
                    kind: .marker))
        }
        if path == .flag {
            try session.setMarker(Marker(id: "flag", name: "Flag", position: frame(100), kind: .marker))
        }
        if grid {
            // From x 350 pt (a trim) or 380 pt: right of the start of "s", inside it for a trim.
            let first = frame(path == .trim ? 350 : 380)
            let lines = TimeGrid(scale: TimelineScale(framesPerPoint: framesPerPoint), rate: session.sampleRate)
                .lines(in: first...frame(900))
            return (session, try #require(lines.first))
        }
        // The target: right of "s" for a move and a range, inside it for a trim of its end, the
        // start of "s" for a flag.
        let target = frame(path == .trim ? 450 : path == .flag ? 300 : 400)
        if path != .flag {
            try session.setMarker(Marker(id: "target", name: "Target", position: target, kind: .chapter))
        }
        return (session, target)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aSnapDragEventFitsOneFrameAtTwoHours() async throws {
        let folder = try TemporaryFolder()
        let app = AppDelegate(recordings: nil)
        let (fixture, peaks) = try MouseEventBenchmark.fixture()
        var n = 0
        for grid in [false, true] {
            for path in Path.allCases {
                for (zoom, framesPerPoint) in MouseEventGroupBenchmark.zooms {
                    n += 1
                    let label = "\(path.rawValue), \(zoom), grid \(grid ? "on" : "off")"
                    let package = folder.url.appending(path: "\(n)")
                    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
                    let (session, target) = try Self.session(
                        fixture, path, framesPerPoint: framesPerPoint, grid: grid)
                    let (sorted, snapped, onTarget) = try await Self.drags(
                        session, peaks, path, target: target, framesPerPoint: framesPerPoint, grid: grid, app: app,
                        folder: package, label: label)
                    print(
                        "MouseEventSnapBenchmark \(label): p50 \(sorted[60]), p95 \(sorted[113]), snapped \(snapped), on the target \(onTarget)"
                    )
                    #expect(snapped >= 60, "\(label): \(snapped) of 130 events snapped")
                    if grid { #expect(onTarget >= 60, "\(label): \(onTarget) of 130 events snapped to the grid line") }
                    expectWithinBudget(sorted[113], MouseEventBenchmark.budget, "\(label): p95 \(sorted[113])")
                }
            }
        }
    }

    /// 130 paced drags of `path`; each must draw the lanes once and change a drawn input. Gives the
    /// sorted times of the last 120, the count of events that showed the guide, and the count of
    /// events whose guide is on `target`.
    static func drags(
        _ session: Session, _ peaks: [FileID: PeakState], _ path: Path, target: Frames, framesPerPoint: Double,
        grid: Bool, app: AppDelegate, folder: URL, label: String
    ) async throws -> ([Duration], Int, Int) {
        app.showsGrid = grid
        let (window, view, model, first) = try await MouseEventBenchmark.lanesAndInputs(
            session, peaks, framesPerPoint: framesPerPoint, app: app, folder: folder)
        var inputs = first
        app.snaps = true
        try #require(window.backingScaleFactor == 2, "this display has scale \(window.backingScaleFactor)")
        if path == .group {
            let ids: Set<ClipID> = [session.tracks[0].clips[1000].id, "s"]
            model.timeline.selection = .clips(try #require(ClipSet(ids)))
            inputs.selection = model.timeline.selection
            view.update(inputs)
            drawNow(window)
        }
        let box = try #require(view.lanes.clipFrame("s"))
        let targetX = Double(target.count) / framesPerPoint
        // How far before the target the moved edge goes at the near point.
        let reach = grid ? 0.0 : 2.0
        // The press and the two pointer x values: the moved edge `reach` and 15 pt before the target.
        let (down, near, far): (NSPoint, Double, Double) =
            switch path {
            case .move, .group:
                (
                    NSPoint(x: box.minX + 10, y: box.minY + 10), box.minX + 10 + targetX - reach - box.minX,
                    box.minX + 10 + targetX - 15 - box.minX
                )
            case .trim: (NSPoint(x: box.maxX - 2, y: box.minY + 10), targetX - reach - 2, targetX - 15 - 2)
            case .range: (NSPoint(x: box.minX - 40, y: 380), targetX - reach, targetX - 15)
            // The flag is at x 100 pt; its press is on it, 3 pt right of the flag line at most.
            case .flag: (NSPoint(x: 100, y: 10), 100 + targetX - 100 - reach, 100 + targetX - 100 - 15)
            }
        let rulerEvents = path == .flag
        func event(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
            rulerEvents
                ? try rulerMouse(type, x, down.y, in: view) : try mouse(type, NSPoint(x: x, y: down.y), in: view)
        }
        if rulerEvents {
            view.ruler.mouseDown(with: try event(.leftMouseDown, down.x))
        } else {
            view.lanes.mouseDown(with: try event(.leftMouseDown, down.x))
        }
        var times: [Duration] = []
        var snapped = 0
        var onTarget = 0
        for number in 1...130 {
            let drag = try event(.leftMouseDragged, number % 2 == 1 ? near : far)
            let (draws, before) = (view.lanes.draws, view.lanes.inputs)
            try await Task.sleep(for: .microseconds(16_700))
            let start = ContinuousClock.now
            if rulerEvents { view.ruler.mouseDragged(with: drag) } else { view.lanes.mouseDragged(with: drag) }
            if path == .range { MouseEventBenchmark.swiftUIUpdate(view, model, inputs) }
            drawNow(window)
            if number > 10 { times.append(ContinuousClock.now - start) }
            if !view.lanes.guide.isHidden {
                snapped += 1
                if abs(view.lanes.guide.position.x - targetX) < 1e-6 { onTarget += 1 }
            }
            try #require(view.lanes.draws == draws + 1, "\(label): event \(number) drew \(view.lanes.draws - draws)")
            try #require(view.lanes.inputs != before, "\(label): event \(number) changed no drawn input")
        }
        let up = try event(.leftMouseUp, down.x)
        if rulerEvents { view.ruler.mouseUp(with: up) } else { view.lanes.mouseUp(with: up) }
        window.close()
        await model.close()
        return (times.sorted(), snapped, onTarget)
    }
}
