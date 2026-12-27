import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleTimeline

/// The timeline in a real session window (decision 0017, timeline-view criteria 16 and 19).
@Suite(.serialized) @MainActor struct TimelineViewTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// Criterion 19: the record-over warning shows only when Record can reach a clip on an armed
    /// track that is not in view. Controls: an armed lane in view does not warn; nothing is in view
    /// before a layout.
    @Test func theRecordOverWarningNeedsAnArmedClipOutOfView() async throws {
        let (window, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 8, seconds: 20), app: app)
        await studio.perform(.seek(.frame(100_000)))
        let visible = TimelineVisible(frames: 0..<737_280, lanes: 0..<5)

        window.armed = ["t7"]
        window.timeline.visible = nil
        #expect(!window.showsRecordOver.isEmpty, "before the first layout")
        window.timeline.visible = visible
        #expect(window.showsRecordOver.reached.map(\.track) == ["t7"], "lane 7 is under the visible lanes")

        window.armed = ["t2"]
        #expect(window.showsRecordOver.isEmpty, "lane 2 is in view")
        window.timeline.visible = TimelineVisible(frames: 200_000..<937_280, lanes: 0..<5)
        #expect(!window.showsRecordOver.isEmpty, "the playhead is before the visible frames")
        await window.close()
    }

    /// Criterion 16: a click at x = 200 pt on lane 2 seeks to 102,400 (± one point of frames) and
    /// selects lane 2 with no in or out point; a Command-click toggles the lane under the pointer,
    /// so it adds lane 1, and then removes lane 2.
    /// The plain click is in the lower third of the clip (the range zone): a click on the upper
    /// part selects the clip (mouse-edits criterion 2). The Command-click is in the lower third
    /// too: on the upper part it toggles the clip (decision 0038).
    @Test func aClickInALaneSeeksThePlayheadAndSelectsItsTrack() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        let (lanesWindow, view) = standaloneLanes(model, studio)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 1000, tracks: ["t1"])

        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 200, y: 180), in: view))
        view.lanes.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 201, y: 181), in: view))
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 201, y: 181), in: view))

        #expect(model.timeline.marks == Marks(tracks: ["t2"]))
        await until("the click seeks") { abs(studio.playhead.count - 102_400) <= 512 }
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 300, y: 80), in: view, flags: .command))
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 300, y: 80), in: view, flags: .command))
        #expect(model.timeline.marks?.tracks == ["t1", "t2"])
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 300, y: 180), in: view, flags: .command))
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 300, y: 180), in: view, flags: .command))
        #expect(model.timeline.marks?.tracks == ["t1"], "Command-click on the track of the plain click removes it")
        lanesWindow.close()
        await model.close()
    }

    /// A session window of `tracks` tracks at its default size, after SwiftUI shows the lanes.
    func openWindow(tracks: Int) async throws -> (SessionWindow, Studio, TimelineScrollView) {
        let window = await app.open(try await timelinePackage(in: folder.url, tracks: tracks, seconds: 20))
        let studio = try #require(await window.opened() ? window.studio : nil)
        await until("the window shows the lanes") {
            window.timelineView?.window != nil && window.timeline.visible != nil
        }
        return (window, studio, try #require(window.timelineView))
    }

    /// The name field of the track header that shows `name`.
    func nameField(_ name: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, field.stringValue == name { return field }
        return view.subviews.lazy.compactMap { self.nameField(name, in: $0) }.first
    }

    /// More tracks than fit the default window of 720 pt: 20 lanes of at least 40 pt.
    static let tracksThatDoNotFit = 20

    /// Code gate 1 item 1: a new window with more lanes than fit shows the top of lane 1 and
    /// frame 0 at the top left of the lanes in view, not under the rulers. The clip view gets the
    /// ruler insets after the first fit.
    @Test func aNewWindowShowsTheStartOfLaneOne() async throws {
        let (window, _, view) = try await openWindow(tracks: Self.tracksThatDoNotFit)

        #expect(view.shown.minY == 0 && view.shown.minX == 0, "\(view.shown)")
        await window.close()
    }
}
