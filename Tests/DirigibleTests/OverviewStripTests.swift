import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// Timeline-navigation criteria N4, N5, N6, N8b: the overview strip above the ruler, its pixels on
/// screen, its render count guard, and its layers with no actions.
@Suite(.serialized) @MainActor struct OverviewStripTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func pane(onScreen: Bool = false) async throws -> (SessionWindow, Studio, NSWindow, TimelinePaneView) {
        try await stripPane(folder, app, onScreen: onScreen)
    }

    /// The SwiftUI update after a change of the Studio session or the Marks.
    func swiftUIUpdate(_ pane: TimelinePaneView, _ model: SessionWindow, _ studio: Studio) {
        pane.scroll.update(laneInputs(model, studio, selection: model.timeline.selection))
    }

    /// N5 (U7, U8): a capture of the window shows the clip rows in the waveform color, the row gap,
    /// the tint of a selected lane in its gap, the band, the ticks, the playhead, the dim outside
    /// the frame, and after an edit the new gap (not a stale image).
    @Test func theOverviewDrawsTheSessionAndTheView() async throws {
        let (model, studio, window, pane) = try await pane(onScreen: true)
        let (view, strip) = (pane.scroll, pane.overview)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m", name: "M", position: 240_000, kind: .marker))
            try s.setMarker(Marker(id: "c", name: "C", position: 384_000, kind: .chapter))
            try s.clear(288_000..<336_000, on: ["t2"])
        }
        model.timeline.marks = Marks(inPoint: 144_000, outPoint: 192_000, tracks: ["t2"])
        swiftUIUpdate(pane, model, studio)
        // 0 to 12 s in view from frame 10,000: the frame starts at a fractional point.
        view.navigate(.zoomTo(Zoom(scale: TimelineScale(framesPerPoint: 400), origin: 10_000), stroke: .changed))
        view.tick(playhead: 432_000, playback: .stopped)
        drawNow(window)
        try await Task.sleep(for: .milliseconds(100))

        // Every row and column comes from the backing scale and the plan, so the test holds on a
        // display of scale 1 and of scale 2.
        let scale = window.backingScaleFactor
        let frame = strip.viewFrame.frame
        #expect(
            (frame.minX * scale).rounded() == frame.minX * scale
                && (frame.maxX * scale).rounded() == frame.maxX * scale,
            "the frame border is on whole pixels: \(frame)")
        #expect(strip.viewFrame.borderWidth == 1)

        let (columns, height) = (Int(strip.bounds.width * scale), Int(strip.bounds.height * scale))
        let plan = OverviewPlan(try #require(strip.inputs), columns: columns, height: height)
        try #require(plan.rows.count == 3 && plan.rows[0].upperBound < plan.rows[1].lowerBound, "\(plan.rows)")
        // The top border of the view frame covers the first rows: 1 pt.
        let border = Int(scale)
        let middle = { (row: Range<Int>) in (row.lowerBound + row.upperBound) / 2 }
        let (clipRow, gapRow) = (middle(plan.rows[0]), plan.rows[0].upperBound)
        let extent = Viewport.extent(end: studio.session.end, rate: 48_000)
        func x(_ frame: Int) -> Double { Double(frame) / extent * strip.bounds.width }
        var shot = try await Shot(window, strip)
        let palette = strip.palette.lanes
        shot.expect(x(48_000), row: clipRow, palette.rms, "the clip rows use the waveform color")
        shot.expect(x(48_000), row: gapRow, palette.lane, "a 1 px gap between the rows")
        shot.expect(
            x(312_000), row: middle(plan.rows[1]), palette.selected(palette.lane),
            "the gap of a selected lane is tinted")
        shot.expect(x(168_000), row: middle(plan.rows[2]), palette.selected(palette.rms), "the band")
        shot.expect(x(504_000), row: clipRow, palette.rms, "the clip before the edit")
        let markerTick = try #require(plan.ticks.first { $0.kind == .marker })
        let chapterTick = try #require(plan.ticks.first { $0.kind == .chapter })
        let (marker, chapter) = (markerTick.column, chapterTick.column)
        shot.expect(column: marker, row: border, palette.marker, "a marker tick")
        #expect(
            !shot.near(column: marker, row: chapterTick.rows.upperBound - 1, palette.marker), "a marker tick is short")
        shot.expect(column: chapter, row: chapterTick.rows.upperBound - 1, palette.chapter, "a chapter tick")
        let markerPixels = (0..<height).filter { shot.near(column: marker, row: $0, palette.marker) }.count
        let chapterPixels = (0..<height).flatMap { row in [chapter, chapter + 1].map { (row, $0) } }
            .filter { shot.near(column: $0.1, row: $0.0, palette.chapter) }.count
        #expect(
            chapterPixels > 3 * markerPixels, "a chapter tick is stronger: \(chapterPixels) against \(markerPixels)")
        #expect(
            !shot.near(column: chapter, row: height - 2, palette.chapter), "the playhead is the only full-height line")
        let playhead = Int(strip.playhead.frame.minX * scale)
        #expect((0..<height).allSatisfy { shot.red(column: playhead, row: $0) }, "the playhead is a full-height line")
        let dimmed = shot.pixel(column: Int(x(720_000) * scale), row: gapRow)
        #expect(dimmed.allSatisfy { $0 < 0xE8 - 20 }, "the part outside the frame is dimmed: \(dimmed)")

        try studio.edit(ripple: false) { s throws(SessionError) in try s.clear(480_000..<528_000, on: ["t1"]) }
        swiftUIUpdate(pane, model, studio)
        drawNow(window)
        try await Task.sleep(for: .milliseconds(100))
        shot = try await Shot(window, strip)
        shot.expect(x(504_000), row: clipRow, palette.lane, "after Split and Delete the gap shows")

        window.appearance = NSAppearance(named: .darkAqua)
        drawNow(window)
        try await Task.sleep(for: .milliseconds(100))
        shot = try await Shot(window, strip)
        shot.expect(x(48_000), row: clipRow, strip.palette.lanes.peak, "the clip rows use the waveform color")
        #expect(strip.palette.lanes.accent != nil, "the dark palette")
        window.close()
        await model.close()
    }
}

/// A pane with 1440 pt of lanes and the 340 pt headers under a 28 pt strip, at 512 frames per
/// point and 100 pt lanes: 3 tracks of a 20 s clip each.
@MainActor func stripPane(_ folder: TemporaryFolder, _ app: AppDelegate, onScreen: Bool = false) async throws
    -> (SessionWindow, Studio, NSWindow, TimelinePaneView)
{
    let (model, studio) = try await timelineModel(
        try await timelinePackage(in: folder.url, tracks: 3, seconds: 20), app: app)
    let window = NSWindow(
        contentRect: NSRect(
            x: 0, y: 0, width: 1440 + HeaderWidth.standard.points + WaveformScaleStrip.width + scrollerWidth,
            height: OverviewGeometry.height + 400 + scrollerWidth),
        styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    let pane = TimelinePaneView(scroll: TimelineScrollView(model: model, studio: studio))
    pane.frame = try #require(window.contentView).bounds
    window.contentView?.addSubview(pane)
    pane.scroll.update(laneInputs(model, studio))
    pane.scroll.update(laneInputs(model, studio))
    // The ticks of the test, not of the display link: a link tick seeks to the Studio playhead.
    pane.scroll.viewWillMove(toWindow: nil)
    if onScreen { window.orderFront(nil) }
    drawNow(window)
    return (model, studio, window, pane)
}

/// A capture of a window, read at the pixels of the strip.
@MainActor struct Shot {
    let image: CGImage
    let bytes: UnsafePointer<UInt8>
    let data: CFData
    /// The pixel of the strip top left in the capture.
    let origin: (x: Int, y: Int)
    let scale: Double

    init(_ window: NSWindow, _ strip: NSView) async throws {
        image = try await TimelineColorTests.capture(window)
        data = try #require(image.dataProvider?.data)
        bytes = try #require(CFDataGetBytePtr(data))
        try #require(image.bitsPerPixel == 32 && image.bitmapInfo.contains(.byteOrder32Little))
        scale = Double(image.width) / window.frame.width
        let top = strip.convert(NSPoint(x: 0, y: 0), to: nil)
        origin = (Int((top.x * scale).rounded()), Int(((window.frame.height - top.y) * scale).rounded()))
    }

    /// RGB of the pixel at `column` and `row` of the strip.
    func pixel(column: Int, row: Int) -> [Int] {
        let (x, y) = (origin.x + column, origin.y + row)
        precondition(
            (0..<image.width).contains(x) && (0..<image.height).contains(y),
            "the pixel \(x), \(y) is in the capture of \(image.width) x \(image.height) pixels")
        let offset = y * image.bytesPerRow + x * 4
        return [Int(bytes[offset + 2]), Int(bytes[offset + 1]), Int(bytes[offset])]
    }

    /// True when the pixel shows the sRGB `color` in the color space of the display, within 3 per
    /// channel: the window server converts the sRGB image to the display.
    func near(column: Int, row: Int, _ color: UInt32) -> Bool {
        func channel(_ shift: UInt32) -> CGFloat { CGFloat((color >> shift) & 0xFF) / 255 }
        let srgb = CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        guard let space = image.colorSpace, let shown = srgb.converted(to: space, intent: .defaultIntent, options: nil),
            let components = shown.components, components.count >= 3
        else { return false }
        let expected = components.prefix(3).map { Int(($0 * 255).rounded()) }
        return zip(pixel(column: column, row: row), expected).allSatisfy { abs($0 - $1) <= 3 }
    }

    /// At the strip point `x`.
    func near(_ x: Double, row: Int, _ color: UInt32) -> Bool { near(column: Int(x * scale), row: row, color) }

    func expect(column: Int, row: Int, _ color: UInt32, _ message: String) {
        #expect(
            near(column: column, row: row, color), "\(message): \(pixel(column: column, row: row)) at \(column), \(row)"
        )
    }

    func expect(_ x: Double, row: Int, _ color: UInt32, _ message: String) {
        expect(column: Int(x * scale), row: row, color, message)
    }

    func red(column: Int, row: Int) -> Bool {
        let rgb = pixel(column: column, row: row)
        return rgb[0] > 180 && rgb[1] < 100 && rgb[2] < 100
    }
}
