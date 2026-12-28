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

    /// Where a marker and a chapter are at one frame, the ruler draws only the name of
    /// the chapter, or of the current marker. The chapter ID is before or after "m1", so the ID does not
    /// decide. Control: a draw of both names puts the long chapter name behind the name or the pill of m1.
    @Test(arguments: ["a1", "z1"] as [MarkerID])
    func oneFrameShowsOneName(chapterID: MarkerID) async throws {
        let (model, _, window, view) = try await lanes()
        let chapter = Marker(id: chapterID, name: "A chapter", position: Self.flag.position, kind: .chapter)
        let x = view.ruler.convert(NSPoint(x: 200, y: 0), from: view.lanes).x
        func names(_ markers: [Marker], current: MarkerID? = nil) throws -> [NSColor] {
            view.ruler.inputs?.markers = Dictionary(uniqueKeysWithValues: markers.map { ($0.id, $0) })
            view.ruler.current = current
            let area = NSRect(x: x + 8, y: 8, width: 72, height: 16)
            let bitmap = try #require(view.ruler.bitmapImageRepForCachingDisplay(in: area))
            view.ruler.cacheDisplay(in: area, to: bitmap)
            return (0..<bitmap.pixelsHigh).flatMap { y in
                (0..<bitmap.pixelsWide).compactMap { bitmap.colorAt(x: $0, y: y)?.usingColorSpace(.sRGB) }
            }
        }

        let chapterName = try names([chapter])
        let bothShowTheChapter = try names([Self.flag, chapter]) == chapterName
        #expect(bothShowTheChapter, "only the name of the chapter")
        let markerIsAnotherName = try names([Self.flag]) != chapterName
        #expect(markerIsAnotherName, "the area shows the name of a flag")
        let currentPill = try names([Self.flag], current: "m1")
        let bothShowTheCurrent = try names([Self.flag, chapter], current: "m1") == currentPill
        #expect(bothShowTheCurrent, "only the name of the current marker")
        window.close()
        await model.close()
    }
}
