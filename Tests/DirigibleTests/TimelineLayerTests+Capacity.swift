import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criterion 7 of the timeline-layer run: the number and the capacity of the surfaces, and the
/// part of the layer that shows.
extension TimelineLayerTests {
    /// Criterion 7: a window at a fraction of a pixel in both axes fits the capacity. The clip
    /// view scrolls by whole pixels, so only a view rect of another caller has such an origin.
    @Test func aFractionalWindowFitsTheCapacity() throws {
        let bounds = CGRect(x: 0, y: 0, width: 20_000, height: 800)
        for (x, y) in [(1333.37, 37.3), (0.2, 99.9), (18_000.49, 250.01)] {
            let window = try #require(
                LaneWindow(
                    view: CGRect(x: x, y: y, width: 1440, height: 376), bounds: bounds, laneHeight: 100, lanes: 8,
                    scale: 2, room: 1440))
            #expect(window.pixels.columns.count <= window.capacity.columns, "columns at \(x)")
            #expect(window.pixels.rows.count <= window.capacity.rows, "rows at \(y)")
        }
    }
}
