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

    /// C5 of run ui-polish-release-10: the line of a flag starts at its box, so it crosses no time. The flags
    /// stand clear of the time labels, which are 1 s (93.75 pt) apart.
    @Test func aMarkerLineStartsAtItsFlag() async throws {
        let (model, _, window, view) = try await lanes()
        let current = Marker(id: "m1", name: "Current", position: 122_880, kind: .marker)
        let other = Marker(id: "m2", name: "Other", position: 168_960, kind: .marker)
        view.ruler.inputs?.markers = [current.id: current, other.id: other]
        view.ruler.current = current.id

        for documentX in [240.0, 330] {
            let x = view.ruler.convert(NSPoint(x: documentX, y: 0), from: view.lanes).x
            func orange(from y: Double) throws -> Int {
                try pixelCount(view.ruler, in: NSRect(x: x, y: y, width: 1, height: 12)) {
                    $0.redComponent > 0.8 && (0.3..<0.75).contains($0.greenComponent) && $0.blueComponent < 0.4
                }
            }
            let (above, below) = (try orange(from: 0), try orange(from: 12))
            #expect(above == 0 && below > 0, "the line at \(documentX) pt: \(above) above its box, \(below) below")
        }
        window.close()
        await model.close()
    }
}
