import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Observation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The follow of the record head during a take (live take view, criteria C27 to C36b, guards G3
/// to G5). The fixture is the default state of `TimelineLiveTests.take`: an empty session, fit
/// zoom (128 frames per point, 184,320 frames in view), origin 0, and a take 1 at frame 0. The
/// tests give `tick` a simulated head, as `displayTick` gives the live head.
extension TimelineFollowTests {
    typealias Lanes = TimelineLiveTests.Lanes

    func take(ticks: Bool = true) async throws -> Lanes {
        try await TimelineLiveTests.take(in: folder, app: app, ticks: ticks)
    }

    /// A take tick with the head at `frame`, then the draw.
    func tick(_ lanes: Lanes, _ frame: Double, taking: Bool = true) {
        lanes.view.tick(playhead: frame, playback: .stopped, taking: taking)
        drawNow(lanes.window)
    }

    /// The overview strip over the lanes, as in the pane of the app.
    func strip(_ lanes: Lanes) -> OverviewStrip {
        let strip = OverviewStrip(
            frame: NSRect(x: 0, y: 0, width: lanes.view.frame.width, height: OverviewGeometry.height))
        lanes.window.contentView?.addSubview(strip)
        (lanes.view.overview, strip.scrollView) = (strip, lanes.view)
        lanes.update()
        return strip
    }

    /// The take ticks at 60 Hz (800 frames each) from `from` to `to`; the turns that they made.
    @discardableResult
    func run(_ lanes: Lanes, from: Double, to: Double) -> Int {
        var turns = 0
        for head in stride(from: from, through: to, by: 800) {
            let origin = lanes.view.origin
            tick(lanes, head)
            if lanes.view.origin != origin { turns += 1 }
        }
        return turns
    }

    // MARK: C33

    @Test func automaticScrollOnDuringATakeShowsTheLiveHead() async throws {
        let lanes = try await take()
        let (model, view) = (lanes.model, lanes.view)
        model.timelineView = view
        model.timeline.follows = false
        run(lanes, from: 800, to: 1_000_000)
        let start = Double(lanes.studio.playhead.count)
        #expect(view.origin == 0 && start < view.visibleFrames, "the Studio playhead is in view: \(start)")

        model.run(.toggleFollow)

        #expect(abs(1_000_000 - view.origin - 0.11 * view.visibleFrames) <= 1, "\(view.origin)")
        await lanes.close()
    }

    // MARK: C36, C36b

    /// The take start (frame 0) and the live head are both in view at 512 frames per point.
    @Test func aZoomKeyInATakeAnchorsOnTheLiveHead() async throws {
        let lanes = try await take()
        let view = lanes.view
        view.show(TimelineScale(framesPerPoint: 512), origin: 0)
        tick(lanes, 480_000)
        let x = (480_000 - view.origin) / view.framesPerPoint
        #expect(view.origin == 0 && x < Double(view.shown.width), "both in view: \(x)")

        lanes.model.timelineView = view
        lanes.model.run(.zoomIn)
        let origin = view.origin
        tick(lanes, 480_000)

        #expect(view.framesPerPoint == 256)
        #expect(abs((480_000 - origin) / view.framesPerPoint - x) <= 1, "the head x: \(x) before")
        #expect(view.origin == origin, "the next tick turns no page")
        await lanes.close()
    }
}
