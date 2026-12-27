import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Mouse-edits criteria 8, 11, and 13 on the time ruler of a real session window: the events go
/// to the ruler as the lanes get theirs.
@Suite(.serialized) @MainActor struct TimelineRulerTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    static let flag = Marker(id: "m1", name: "Intro", position: 102_400, kind: .marker)

    /// The lanes of two tracks at 512 frames per point (`standaloneLanes`) with marker m1 at
    /// 102,400 (x 200 pt). The playhead is at the end of the session (960,000).
    func lanes() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setMarker(Self.flag) }
        let (window, view) = standaloneLanes(model, studio)
        return (model, studio, window, view)
    }

    /// The lanes of a session window, through SwiftUI, with m1 on the ruler, and the x of m1.
    func openedLanes() async throws -> (SessionWindow, Studio, TimelineScrollView, Double) {
        let (model, studio, _, view) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20))
        model.edit(ripple: false) { s throws(SessionError) in try s.setMarker(Self.flag) }
        await until("the ruler shows the flag") { view.ruler.inputs?.markers["m1"] != nil }
        return (model, studio, view, try #require(view.ruler.inputs?.geometry.x(of: Self.flag.position)))
    }

    func press(_ view: TimelineScrollView, _ x: Double, _ y: Double = 10) throws {
        view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, x, y, in: view))
    }

    func drag(_ view: TimelineScrollView, _ x: Double, _ y: Double = 10) throws {
        view.ruler.mouseDragged(with: try rulerMouse(.leftMouseDragged, x, y, in: view))
    }

    func release(_ view: TimelineScrollView, _ x: Double, _ y: Double = 10) throws {
        view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, x, y, in: view))
    }

    /// Criterion 8, the ruler (plan gate 2 item 1): with a track name field focused, a ruler
    /// mouse-down makes the lanes the first responder, so Esc ends the flag drag, not the edit of
    /// the field. It proves the routing only (manual check M3).
    @Test func escapeDuringAFlagDragWithAFocusedFieldReachesTheGesture() async throws {
        let (model, studio, view, x) = try await openedLanes()
        let window = try #require(view.window)
        _ = try await focusName(in: window)

        try press(view, x + 1)
        try drag(view, x + 21)
        #expect(view.lanes.inputs?.session.markers["m1"]?.position != Self.flag.position, "the preview")

        window.sendEvent(try cgKey(53))

        #expect(view.lanes.inputs?.session == studio.session, "Esc drops the preview")
        try release(view, x + 21)
        #expect(studio.session.markers["m1"] == Self.flag, "the mouse-up after Esc commits nothing")
        model.undo()
        #expect(studio.session.markers.isEmpty && !studio.canUndo, "only the entry of the marker")
        await model.close()
    }

    /// Criterion 11: a drag of the flag by 50 pt moves m1 to 128,000 in one undo entry, makes it
    /// the current marker, and does not seek.
    @Test func aFlagDragMovesTheMarkerInOneUndoEntry() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session

        try press(view, 201)
        try drag(view, 226)
        try drag(view, 251)
        #expect(view.ruler.inputs?.markers["m1"]?.position == 128_000, "the preview")
        #expect(studio.session == before)
        try release(view, 251)
        await Task { @MainActor in }.value

        #expect(studio.session.markers["m1"]?.position == 128_000 && model.timeline.marker == "m1")
        #expect(studio.playhead == 960_000, "no seek")
        model.undo()
        #expect(studio.session == before)
        window.close()
        await model.close()
    }

    /// The BGRA pixels of a capture of `window` in `rect` (window points). The rect must be in the
    /// capture: a read outside it reads memory outside the image.
    static func pixels(of rect: NSRect, _ image: CGImage, _ window: NSWindow) throws -> [UInt32] {
        let data = try #require(image.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        let scale = Double(image.width) / window.frame.width
        // The capture has row 0 at the top of the window; the window has y 0 at the bottom.
        let rows = Int((window.frame.height - rect.maxY) * scale)..<Int((window.frame.height - rect.minY) * scale)
        let columns = Int(rect.minX * scale)..<Int(rect.maxX * scale)
        try #require(
            rows.clamped(to: 0..<image.height) == rows && columns.clamped(to: 0..<image.width) == columns,
            "the rect \(rect) is in the capture of \(image.width) x \(image.height) pixels")
        return rows.flatMap { y in
            columns.map { x in UnsafeRawPointer(bytes + y * image.bytesPerRow + x * 4).loadUnaligned(as: UInt32.self) }
        }
    }

    /// C14 on a real window with View > Snap on and no selection: a drag of 10 pt in the time area
    /// makes a range on all tracks by default from the press frame (C51, U39), and the playhead ends
    /// at the in point.
    @Test func aRulerDragEndsWithThePlayheadAtTheInPoint() async throws {
        let (model, studio, window, view) = try await lanes()
        let tracks = Set(studio.session.tracks.map(\.id))
        try #require(tracks.count == 2)

        try press(view, 300)
        try drag(view, 310)
        try release(view, 310)
        await until("the seek lands") { studio.playhead == 153_600 }

        #expect(
            model.timeline.marks == Marks(inPoint: 153_600, outPoint: 158_720, tracks: tracks, tracksByDefault: true))
        window.close()
        await model.close()
    }

    /// The ruler menu at the document x `x`.
    func menu(_ view: TimelineScrollView, _ x: Double) throws -> NSMenu? {
        view.ruler.menu(for: try rulerMouse(.rightMouseDown, x, 10, in: view))
    }

    /// Criterion 13: Add Marker and Add Chapter at the clicked frame, not at the playhead; Delete
    /// Marker only on a flag. Each item is one undo entry.
    @Test func theRulerMenuAddsAtTheClickAndDeletesTheFlag() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session

        let empty = try #require(try menu(view, 400))
        #expect(
            empty.items.map(\.title) == [
                L10n.menuMarkersAdd.text, L10n.menuMarkersAddChapter.text, L10n.menuMarkersDelete.text,
            ])
        #expect(empty.items.map(\.isEnabled) == [true, true, false])
        empty.performActionForItem(at: 0)
        let added = try #require(studio.session.markers.values.first { $0.id != "m1" })
        #expect(added.position == 204_800 && added.kind == .marker && model.timeline.marker == added.id)
        try #require(try menu(view, 600)).performActionForItem(at: 1)
        #expect(studio.session.markers.values.contains { $0.kind == .chapter && $0.position == 307_200 })

        let onFlag = try #require(try menu(view, 201))
        #expect(onFlag.items[2].isEnabled)
        onFlag.performActionForItem(at: 2)
        #expect(studio.session.markers["m1"] == nil && studio.session.markers.count == 2)

        model.undo()
        model.undo()
        model.undo()
        #expect(studio.session == before, "one undo entry for each item")
        window.close()
        await model.close()
    }
}

/// A capture of `window` after a draw. The window server shows a flushed frame some milliseconds
/// later, and no signal tells when.
@MainActor func settledCapture(_ window: NSWindow) async throws -> CGImage {
    drawNow(window)
    try await Task.sleep(for: .milliseconds(200))
    return try await TimelineColorTests.capture(window)
}
