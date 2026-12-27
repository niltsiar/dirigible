import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// The current marker on the time ruler (beta fixes criteria M1 to M3, `ui-panel.md` item 2).
extension TimelineRulerTests {
    /// Criterion 11: a click on a flag makes it the current marker and seeks to it. Criterion M1:
    /// the ruler gets the current marker on the next SwiftUI pass.
    @Test func aFlagClickMakesItTheCurrentMarkerAndSeeks() async throws {
        let (model, studio, view, x) = try await openedLanes()
        #expect(view.ruler.current == nil)

        try press(view, x + 1)
        try release(view, x + 2)

        #expect(model.timeline.marker == "m1")
        await until("the flag click seeks") { studio.playhead == 102_400 }
        await until("the ruler shows the current marker") { view.ruler.current == "m1" }
        #expect(studio.session.markers["m1"] == Self.flag, "a click edits nothing")
        await model.close()
    }
}
