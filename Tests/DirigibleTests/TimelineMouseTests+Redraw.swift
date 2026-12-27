import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Decision 0020, the dirty rect: the rects that a drag, an edit, and a new width redraw.
extension TimelineMouseTests {
    /// Decision 0022: an edit far away (new Marks of x 400 to 800, drawn at x 399 to 802) adds
    /// nothing to the draws of a drag after it. c1 is x 200 to 300: the first event draws x 199 to
    /// 351, the next x 249 to 361. The timeline-scroll run drew the union of both, then all lanes.
    @Test func aDragAfterAnEditFarAwayDrawsOnlyTheEvents() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.trim("c1", to: 102_400..<153_600) }
        let (window, view) = standaloneLanes(model, studio)
        view.update(
            laneInputs(
                model, studio, selection: .range(Marks(inPoint: 204_800, outPoint: 409_600, tracks: ["t1", "t2"]))))
        drawNow(window)
        #expect(view.lanes.drawnRect == NSRect(x: 399, y: 0, width: 403, height: 200), "the Marks")
        try press(view, 250, 10)

        try drag(view, 300, 10)
        drawNow(window)
        #expect(view.lanes.drawnRect == NSRect(x: 199, y: 0, width: 152, height: 200), "the first event")
        try drag(view, 310, 10)
        drawNow(window)
        #expect(view.lanes.drawnRect == NSRect(x: 249, y: 0, width: 112, height: 200), "only the event")

        try release(view, 310, 10)
        window.close()
        await model.close()
    }
}
