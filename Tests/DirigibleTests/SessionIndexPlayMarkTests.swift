import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The play mark of the index list. The fixture is that of `SessionIndexWindowTests`: the rows are
/// a (0), h1, m1, b (48,000), c (192,000), and m2 (240,000). With `markers`, 40 more markers show.
@Suite(.serialized) @MainActor struct SessionIndexPlayMarkTests {
    let base: SessionIndexWindowTests

    init() throws { base = try SessionIndexWindowTests() }

    static let play = Playback.playing(Shuttle(direction: .forward, rate: .one))

    /// The window with the list shown. The display link does not tick the lanes here, so a test gives
    /// each tick. With `markers`, the 40 more markers show.
    func open(markers: Bool = false) async throws -> (SessionWindow, Studio, TimelineScrollView, IndexTableView) {
        let (model, studio, window) = try await base.open()
        let view = try #require(model.timelineView)
        view.linkProxy?.view = nil
        let table = try #require(model.leadingPane.table)
        if markers { try base.addMarkers(to: studio) }
        await until("the table shows its rows") { table.numberOfRows == (markers ? 46 : 6) }
        window.contentView?.layoutSubtreeIfNeeded()
        return (model, studio, view, table)
    }

    /// The head of a stopped tick.
    func at(_ frame: Int, _ view: TimelineScrollView) { view.tick(playhead: Double(frame), playback: .stopped) }

    @Test func aListScrollHoldsTheIndexFollow() async throws {
        let (model, _, view, table) = try await open(markers: true)
        let scroll = try #require(table.enclosingScrollView)
        let mark = table.mark
        let top = scroll.contentView.bounds.minY
        func userScroll(to y: Double) {
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        }
        at(0, view)
        run(view, from: 1, to: 2)
        userScroll(to: top)
        #expect(mark.hold.isEmpty, "a live scroll with no move holds nothing")
        userScroll(to: top + 100)
        #expect(mark.hold == .listScroll, "a list scroll during play holds the index follow")
        run(view, from: 3, to: 123)
        #expect(scroll.contentView.bounds.minY == top + 100, "120 ticks past the last row in view: no scroll")
        #expect(!model.timeline.followHeld, "the lanes hold is apart from the list hold")

        at(0, view)
        run(view, from: 1, to: 123)
        #expect(mark.hold.isEmpty, "a play start ends the hold")
        #expect(scroll.contentView.bounds.minY > top + 100, "Stop and Play: the list scrolls")

        at(0, view)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
        run(view, from: 1, to: 2)
        model.leadingPane.search = "Mark"
        await runLoopPass()
        #expect(mark.hold == .search, "a search key during play holds the index follow")
        let shown = scroll.contentView.bounds.minY
        run(view, from: 3, to: 123)
        #expect(scroll.contentView.bounds.minY == shown, "a search key during play: no scroll")
        await model.close()
    }

    /// The play ticks `first` to `last`, each 20,000 frames after the one before.
    func run(_ view: TimelineScrollView, from first: Int, to last: Int) {
        for step in first...last { view.tick(playhead: Double(step * 20_000), playback: Self.play) }
    }
}
