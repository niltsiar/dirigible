import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 1b criteria H6 and H7: the header rows show one line under 56 pt, the name is 13 pt, the
/// name field and the route menu flex with the header width, and each row has a separator at the
/// lane edge. The rows are AppKit views under the hosting view (probe Q2), so the tests read the
/// frames of the SwiftUI hosts of the controls.
@Suite(.serialized) @MainActor struct HeaderRowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// The model of a 2-track package.
    func model(tracks: Int = 2) async throws -> (SessionWindow, Studio) {
        try await timelineModel(try await timelinePackage(in: folder.url, tracks: tracks, seconds: 1), app: app)
    }

    /// The rows in a hosting view of the header `width`, as the header ruler hosts them.
    func rows(
        _ model: SessionWindow, _ studio: Studio, laneHeight: Double, width: Double,
        gates: HeaderGates = HeaderGates()
    ) -> (NSWindow, NSView) {
        let size = NSSize(width: width, height: laneHeight * Double(studio.session.tracks.count))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(
            rootView: TrackHeaders(model: model, studio: studio, laneHeight: laneHeight, selected: [], gates: gates))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView?.addSubview(host)
        host.layoutSubtreeIfNeeded()
        drawNow(window)
        return (window, host)
    }

    /// The SwiftUI hosts of the AppKit controls under `view`, in the coordinates of `root`.
    func controls(_ view: NSView, in root: NSView) -> [(kind: String, frame: NSRect, view: NSView)] {
        let name = String(describing: type(of: view))
        var found: [(String, NSRect, NSView)] = []
        if name.hasPrefix("PlatformViewHost") {
            let kind =
                name.contains("TextField")
                ? "name"
                : name.contains("Progress")
                    ? "meter"
                    : name.contains("TrackFader") ? "fader" : name.contains("TrackPanDial") ? "pan" : "route"
            found.append((kind, view.convert(view.bounds, to: root), view))
        }
        return found + view.subviews.flatMap { controls($0, in: root) }
    }

    @Test func aRowUnder56PointsShowsOneLine() async throws {
        let (model, studio) = try await model()
        // The route control is on the line of the name at 55 pt and under it at 56 pt.
        func routeUnderName(_ host: NSView) -> [Bool] {
            let found = controls(host, in: host)
            let names = found.filter { $0.kind == "name" }.map(\.frame)
            let routes = found.filter { $0.kind == "route" }.map(\.frame)
            return zip(names, routes).map { $1.midY > $0.maxY }
        }
        let (short, low) = rows(model, studio, laneHeight: 55, width: 340)
        #expect(routeUnderName(low) == [false, false], "one line at 55")
        let (tall, high) = rows(model, studio, laneHeight: 56, width: 340)
        #expect(routeUnderName(high) == [true, true], "two lines at 56")
        short.close()
        tall.close()
        await model.close()
    }

    /// The arm, Monitor, M, S, and `FX` boxes are 18 x 18 pt, and a row cuts none of them: at the least
    /// lane height, at 50 pt, and at 56 pt, the least height of a row with two lines.
    @Test func noLaneHeightCutsABox() async throws {
        let (model, studio) = try await model(tracks: 3)
        for lane in [LaneHeight.steps[0], 50, 56] {
            let (window, host) = rows(model, studio, laneHeight: lane, width: 340)
            let boxes = viewFrames("FocusRingView", under: host, in: host)
            #expect(boxes.count == 15, "five boxes in each row at \(lane) pt: \(boxes)")
            for box in boxes {
                let top = (box.midY / lane).rounded(.down) * lane
                #expect(box.size == NSSize(width: 18, height: 18), "the size at \(lane) pt: \(box)")
                // The separator has the last point of the row.
                #expect(box.minY >= top && box.maxY <= top + lane - 1, "a cut box at \(lane) pt: \(box)")
            }
            window.close()
        }
        await model.close()
    }

    /// The `FX` button of a mono row is over the one of a stereo row, on one line and on two.
    @Test func theFXButtonsMakeAColumn() async throws {
        let (model, studio) = try await model(tracks: 1)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t2", name: "T2", layout: .stereo)
        }
        for lane in [50.0, 100] {
            // The widest header: a squeezed layout text has the same width in each row.
            let (window, host) = rows(model, studio, laneHeight: lane, width: 480)
            let starts = headerFXBoxes(under: host, in: host).map(\.minX)
            #expect(starts.count == 2 && Set(starts).count == 1, "FX starts at \(starts) at \(lane) pt")
            window.close()
        }
        await model.close()
    }

    /// The glyph of a bypassed `FX` box has the color of the off glyph, so it does not merge with the
    /// accent line. The content here is a full rectangle, read at a point off the line and the border.
    @Test func aBypassedFXGlyphHasTheLabelColor() throws {
        func glyph(_ state: FXState) throws -> NSColor? {
            let renderer = ImageRenderer(content: FXBox(state: state, pressed: false) { Rectangle() })
            return NSBitmapImageRep(cgImage: try #require(renderer.cgImage)).colorAt(x: 5, y: 5)
        }
        #expect(try glyph(.bypassed) == glyph(.off))
    }

    /// Code gate 3 item 1: the rows take the layout as a Bool, not the width, so a header width
    /// change that keeps the layout runs no row body. A time gate did not see a width input.
    @Test func aWidthChangeThatKeepsTheLayoutRunsNoRowBody() async throws {
        let (model, studio) = try await model()
        let (window, host) = rows(model, studio, laneHeight: 100, width: 340)
        model.headerRuns.rows = 0
        host.frame.size.width = 360
        host.layoutSubtreeIfNeeded()
        drawNow(window)
        #expect(model.headerRuns.rows == 0, "no row body at a width change: \(model.headerRuns.rows)")
        // 200 pt is under the 208 pt of M and S on two lines, so the rows change.
        host.frame.size.width = 200
        host.layoutSubtreeIfNeeded()
        drawNow(window)
        #expect(model.headerRuns.rows > 0, "a row body at a layout change")
        window.close()
        await model.close()
    }

    /// Code gate 1 item 4 and code gate 2 items 3 to 5: a lane under 56 pt still shows a route
    /// control and the live state of a take on its one line: a red symbol for a lost device, an
    /// orange one for dropped frames, none with no state, and nothing in the handle strip. The layout
    /// text shows from `TrackHeaders.layoutWidth`. The symbols are SwiftUI drawing, so the test
    /// reads a window capture.
    @Test func aOneLineRowShowsTheRouteAndTheState() async throws {
        let (model, studio) = try await model(tracks: 3)
        studio.liveTracks["t1"] = LiveTrack(state: .deviceLost, droppedFrames: 0, peak: 0)
        // The short-term text of run 9b takes room too (code gate 1, K2).
        studio.liveTracks["t2"] = LiveTrack(
            state: .recording, droppedFrames: 3, peak: 0.1, shortTerm: LUFS(value: -17.4))
        // Every row is armed: the red arm boxes are left of the counted columns.
        model.armed = Set(studio.session.tracks.map(\.id))
        // Each gate is the tightest one-line row with the part that it adds.
        let (layout, loudness) = (TrackHeaders.layoutWidth, TrackHeaders.compactLoudnessWidth)
        for width in [180.0, TrackHeaders.panWidth, loudness - 1, loudness, layout - 1, layout, 340] {
            let (window, host) = rows(model, studio, laneHeight: 50, width: width)
            let found = controls(host, in: host)
            #expect(found.filter { $0.kind == "route" }.count == 3, "a route control in each row at \(width)")
            for control in found {
                #expect(
                    control.frame.minX >= 8 && control.frame.maxX <= width - 8,
                    "inside the one-line row at \(width): \(control.kind) \(control.frame)")
            }
            // Every view stays inside the row, also at 180 pt, where the name field gives way.
            let out = outside(host, width: width)
            #expect(out.isEmpty, "inside the one-line row at \(width): \(out)")
            // The layout text is between the pan dial, or `FX` with no dial, and the route symbol, from
            // the layout gate.
            let fx = headerFXBoxes(under: host, in: host).first { $0.midY < 50 }
            let left = try #require(found.first { $0.kind == "pan" }?.frame ?? fx).maxX
            let route = try #require(found.first { $0.kind == "route" }?.frame)
            if width >= layout {
                #expect(route.minX - left > 20, "the layout text shows on one line at \(width)")
            } else {
                #expect(route.minX - left < 20, "no layout text on one line at \(width)")
            }
            window.orderFront(nil)
            drawNow(window)
            try await Task.sleep(for: .milliseconds(200))
            let capture = try await TimelineColorTests.capture(window)
            let rightOfArm = try rightOfArm(host)
            func count(_ lane: Int, x: ClosedRange<Double>? = nil, _ color: (UInt32) -> Bool) throws -> Int {
                let columns = x ?? rightOfArm...width
                let rect = host.convert(
                    NSRect(
                        x: columns.lowerBound, y: Double(lane) * 50, width: columns.upperBound - columns.lowerBound,
                        height: 50),
                    to: nil)
                return try TimelineRulerTests.pixels(of: rect, capture, window).filter(color).count
            }
            let (red, orange) = (Self.isRed, Self.isOrange)
            #expect(try count(0, red) > 10, "the state symbol shows in the row of the lost device at \(width)")
            #expect(try count(0, x: (width - 6)...width, red) == 0, "no state symbol in the handle strip at \(width)")
            #expect(try count(1, orange) > 10, "the dropped-frames symbol shows at \(width)")
            #expect(
                try count(1, x: (width - 6)...width, orange) == 0,
                "no dropped-frames symbol in the handle strip at \(width)")
            #expect(try count(1, red) == 0, "no fault symbol for dropped frames at \(width)")
            #expect(try count(2, red) + count(2, orange) == 0, "no state symbol in a row with no state at \(width)")
            window.close()
        }
        await model.close()
    }

    /// The one-line row shows the short-term text from 262 pt, the width that the guide and the
    /// tooltip give: the text after the meter moves the meter to the left. At 261 pt the meter stays.
    @Test func theOneLineRowShowsTheLoudnessFrom262Points() async throws {
        let (model, studio) = try await model()
        func meterX(_ width: Double, _ shortTerm: LUFS?) throws -> Double {
            studio.liveTracks["t2"] = LiveTrack(state: .recording, droppedFrames: 0, peak: 0.1, shortTerm: shortTerm)
            let (window, host) = rows(model, studio, laneHeight: 50, width: width)
            defer { window.close() }
            let meters = controls(host, in: host).filter { $0.kind == "meter" }
            try #require(meters.count == 1, "one meter at \(width)")
            return meters[0].frame.minX
        }
        for (width, shows) in [(261.0, false), (262, true), (340, true)] {
            let moved = try meterX(width, nil) - meterX(width, LUFS(value: -17.4))
            #expect(shows ? moved > 10 : moved == 0, "the text moved the meter \(moved) pt at \(width)")
        }
        await model.close()
    }

    @Test func theNameIs13Points() async throws {
        let (model, studio) = try await model()
        let (window, host) = rows(model, studio, laneHeight: 100, width: 340)
        let names = controls(host, in: host).filter { $0.kind == "name" }
        let fields = names.compactMap { $0.view.subviews.first as? NSTextField }
        #expect(fields.count == 2 && fields.allSatisfy { $0.font?.pointSize == 13 }, "name font: \(fields.map(\.font))")
        window.close()
        await model.close()
    }

    @Test func theNameAndRouteFlexWithTheHeaderWidth() async throws {
        let (model, studio) = try await model()
        var names: [Double: Double] = [:]
        // The growth is measured from 400 pt: in this process the layout text is its key, about
        // 95 pt wide, and the pan dial cuts it under that width.
        let layout = TrackHeaders.layoutTwoLineWidth
        for width in [180.0, layout - 1, layout, 340, 400, 480] {
            let (window, host) = rows(model, studio, laneHeight: 100, width: width)
            let found = controls(host, in: host)
            #expect(
                found.filter { $0.kind != "fader" && $0.kind != "pan" }.count == 4,
                "\(width): name and route in each row, and no check box"
            )
            for control in found {
                #expect(
                    control.frame.minX >= 8 && control.frame.maxX <= width - 8,
                    "inside the row at \(width): \(control.kind) \(control.frame)")
            }
            // The route label of a long device name is not in this process: `L10n` gives the key
            // of the route text, not the name. Phase 7 checks the cut on a screenshot (M3h).
            names[width] = found.first { $0.kind == "name" }.map { Double($0.frame.width) }
            // A two-line row shows the layout text right of the pan dial from the layout gate.
            let dialEnd = found.first { $0.kind == "pan" }.map { Double($0.frame.maxX) } ?? 0
            let room = width - 8 - dialEnd
            let shows = width >= layout
            #expect(shows ? room > 20 && room < 120 : abs(room) < 1, "the layout text at \(width): \(room) pt")
            window.close()
        }
        let (n180, n400, n480) = (names[180] ?? 0, names[400] ?? 0, names[480] ?? 0)
        #expect(abs(n480 - n400 - 80) <= 1, "the name grows: \(n400) to \(n480)")
        #expect(n180 >= 60, "the name minimum: \(n180)")
        await model.close()
    }

    /// Code gate 1 item 1: the row layout comes from the header width and the lane height, not from
    /// the text. A long typed name keeps the same field and its focus, and commits nothing.
    @Test func aLongTypedNameKeepsTheFieldAndTheFocus() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20))
        let editor = try await focusName(in: window)
        let field = try #require(editor.delegate as? NSTextField)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        let draft = String(repeating: "Long name ", count: 4)
        // One insert and one layout pass: a longer test gave the key status of the test process
        // to the window of another suite, and a field with no focus commits its name.
        editor.insertText(draft, replacementRange: editor.selectedRange())
        window.contentView?.layoutSubtreeIfNeeded()
        drawNow(window)
        try #require(model.drafts["t1"] == "T1" + draft, "the typed name is a draft")
        #expect(field.window === window && window.firstResponder === editor, "the same field keeps the focus")
        #expect(editor.delegate === field, "the same field keeps the focus: the editor")
        #expect(
            studio.session.track("t1")?.name == "T1",
            "no rename before Return: \(studio.session.track("t1")?.name ?? "")")
        await model.close()
    }

    /// C11: row 1 shows the pan dial after the name, on one line from its gate, and on two lines at each
    /// width: the minimum and the box gates are the tightest. With the dial, the name of a plain row
    /// keeps its 54 or 60 pt. Under the gate no dial shows.
    @Test func thePanDialShowsFromItsGate() async throws {
        let (model, studio) = try await model()
        func found(_ lane: Double, _ width: Double) -> [(kind: String, frame: NSRect, view: NSView)] {
            let (window, host) = rows(model, studio, laneHeight: lane, width: width)
            defer { window.close() }
            return controls(host, in: host)
        }
        let under = found(50, TrackHeaders.panWidth - 1).filter { $0.kind == "pan" }
        #expect(under.isEmpty, "one line: no dial at \(TrackHeaders.panWidth - 1)")
        for (lane, width) in [
            (50.0, TrackHeaders.panWidth), (100, 180), (100, TrackHeaders.monitorTwoLineWidth),
            (100, TrackHeaders.muteSoloTwoLineWidth),
        ] {
            let from = found(lane, width)
            let (dials, names) = (from.filter { $0.kind == "pan" }, from.filter { $0.kind == "name" })
            try #require(dials.count == 2 && names.count == 2, "\(lane) pt lanes: a dial in each row at \(width)")
            for (dial, name) in zip(dials, names) {
                #expect(dial.frame.minX > name.frame.maxX, "the dial is after the name: \(dial.frame)")
                #expect(abs(dial.frame.midY - name.frame.midY) < 2, "the dial is on line 1: \(dial.frame)")
                #expect(dial.frame.size == NSSize(width: 18, height: 18), "the dial size: \(dial.frame)")
                #expect(dial.frame.maxX <= width - 8, "the dial is inside the row: \(dial.frame)")
                #expect(name.frame.width >= (lane >= 56 ? 60 : 54), "the name keeps its minimum: \(name.frame)")
            }
        }
        await model.close()
    }

    /// A 1 pt separator at the bottom of each row: at x 4 pt in the header column, the pixel row
    /// at the bottom point of a row is darker than the pixel 4 pt above it.
    @Test func eachRowHasASeparatorAtTheLaneEdge() async throws {
        let (model, _, window, view) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20))
        window.appearance = NSAppearance(named: .aqua)
        drawNow(window)
        try await Task.sleep(for: .milliseconds(200))
        let capture = try await TimelineColorTests.capture(window)
        let laneHeight = try #require(view.lanes.inputs?.laneHeight)
        let x = view.headers.convert(NSPoint(x: 4, y: 0), to: nil).x
        for lane in 1...2 {
            let bottom = view.lanes.convert(NSPoint(x: 0, y: Double(lane) * laneHeight - 0.5), to: nil).y
            let edge = try TimelineRulerTests.pixels(
                of: NSRect(x: x, y: bottom, width: 0.5, height: 0.5), capture, window)
            let above = try TimelineRulerTests.pixels(
                of: NSRect(x: x, y: bottom + 4, width: 0.5, height: 0.5), capture, window)
            let (a, b) = (try #require(edge.first), try #require(above.first))
            let darker = [16, 8, 0].allSatisfy { Int(b >> UInt32($0) & 0xFF) - Int(a >> UInt32($0) & 0xFF) >= 8 }
            #expect(darker, "separator at lane \(lane): \(String(a, radix: 16)) against \(String(b, radix: 16))")
        }
        await model.close()
    }
}
