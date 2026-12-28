import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The end of a take keeps the view (live take view, C35): the hand-off and a finalize error are
/// not a seek, a Retry is not a take start, and a navigation input drops the held end.
extension TimelineFollowTests {
    // MARK: C35

    /// Ticks from `from` to `seconds`, the stop, and one tick of the frozen head. A take of 10 s
    /// at the default state turns the page 3 times, and the right edge of the view (644,045)
    /// is then past the width of 10 s, the shortest timeline.
    func recordAndStop(_ lanes: Lanes, from: Double = 800, seconds: Double = 10) {
        run(lanes, from: from, to: seconds * 48_000)
        lanes.stop(at: seconds)
        tick(lanes, seconds * 48_000)
    }

    /// A mouse-down under the last lane holds a page turn, and the take ends before the mouse-up.
    @Test func aPageTurnThatWaitsInATakeEndsWithTheTake() async throws {
        let lanes = try await take()
        let view = lanes.view
        let point = NSPoint(x: 300, y: 300)
        let (down, up) = (try mouse(.leftMouseDown, point, in: view), try mouse(.leftMouseUp, point, in: view))

        view.lanes.mouseDown(with: down)
        tick(lanes, 480_000)
        try #require(view.origin == 0, "the turn waits for the mouse-up")
        lanes.stop(at: 10)
        tick(lanes, 480_000)
        try lanes.handOff(seconds: 10)
        tick(lanes, 480_000, taking: false)
        lanes.update()
        view.lanes.mouseUp(with: up)
        tick(lanes, 480_000, taking: false)

        #expect(view.origin == 0, "the page turned to \(view.origin)")
        await lanes.close()
    }

    /// A finalize error: the session has no take, so its width is the view; the view stays.
    @Test func aFinalizeErrorKeepsTheView() async throws {
        let lanes = try await take()
        let (model, view, studio) = (lanes.model, lanes.view, lanes.studio)
        recordAndStop(lanes)
        let (origin, held) = (view.origin, model.timeline.followHeld)
        try #require(origin > 0, "a turn in the take")

        studio.dropLiveTake()
        studio.transport = .idle
        tick(lanes, Double(studio.playhead.count), taking: false)
        tick(lanes, Double(studio.playhead.count), taking: false)

        #expect(view.origin == origin, "\(view.origin) after the error, \(origin) before")
        #expect(model.timeline.followHeld == held)
        await lanes.close()
    }
}
