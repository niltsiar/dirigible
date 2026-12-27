import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The partial live draws give the pixels of a full draw of the same state (live take view,
/// Phase 7 findings V1 and V2). A partial draw changes only its dirty rect, so a column that an
/// input changes outside that rect keeps old pixels on screen.
extension TimelineLiveTests {
    /// The front pixels of `lanes` in the columns from `from` to `to` seconds; nil for a row
    /// outside the surface. It reads each row once: a read per pixel (`pixel(column:row:)` copies
    /// the row) held the main actor for seconds, and a play test of another suite failed.
    func pixels(_ take: Lanes, from: Double, to: Double, lanes: Range<Int>) throws -> [[UInt32]?] {
        let window = try #require(take.view.lanes.surfaces.shown)
        let first = window.pixels.columns.lowerBound
        let columns = try take.column(from) - first..<take.column(to) - first
        return window.rows(of: lanes).map { take.view.lanes.surfaces.frontRow($0).map { Array($0[columns]) } }
    }
}
