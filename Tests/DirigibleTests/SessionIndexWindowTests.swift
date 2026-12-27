import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The index pane on a real session window. The session has tracks Host and Guest, the clips a, b, and c,
/// the marker m1 and the chapter h1 at 48,000, and the marker m2 at 240,000.
@Suite(.serialized) @MainActor struct SessionIndexWindowTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    let app: AppDelegate
    let hal = CountingHAL()

    init() throws {
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func package(routed: Bool = false) async throws -> URL {
        let url = folder.url.appending(path: "i-\(UUID().uuidString).dirigible")
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            var session = Session(sampleRate: 48_000)
            for (id, path) in [("fa", "Capture/take1-1-1.wav"), ("fb", "Café intro.wav"), ("fc", "take2.wav")] {
                try session.addFile(AudioFile(id: FileID(id), path: path, layout: .mono, length: 480_000))
            }
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            if routed { try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1") }
            try session.place(Clip(id: "a", file: "fa", start: 0, offset: 0, length: 96_000), on: "t1")
            try session.place(Clip(id: "b", file: "fb", start: 48_000, offset: 0, length: 96_000), on: "t2")
            try session.place(Clip(id: "c", file: "fc", start: 192_000, offset: 0, length: 96_000), on: "t1")
            try session.setMarker(Marker(id: "m1", name: "Breath", position: 48_000, kind: .marker))
            try session.setMarker(Marker(id: "h1", name: "Intro", position: 48_000, kind: .chapter))
            try session.setMarker(Marker(id: "m2", name: "Cut here", position: 240_000, kind: .marker))
            try session.write(to: url)
        }.value
        return url
    }

    func open(shown: Bool = true, routed: Bool = false) async throws -> (SessionWindow, Studio, NSWindow) {
        let (model, studio, window, _) = try await openLanes(app, try await package(routed: routed))
        if shown { model.toggleIndex() }
        await until("the window lays out") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.leadingPane.shown == shown && (!shown || model.leadingPane.table != nil)
        }
        return (model, studio, window)
    }

    func views<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        let own: [T] = (view as? T).map { [$0] } ?? []
        return own + view.subviews.flatMap { views(type, in: $0) }
    }

    func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

    /// Zooms in, scrolls to 0, and waits until the lanes show the start only.
    func showStartOnly(_ view: TimelineScrollView, in window: NSWindow) async {
        view.navigate(.zoom(by: 0.02))
        view.scroll(toFrame: 0)
        await until("the lanes show the start only") {
            drawNow(window)
            return view.origin == 0 && view.visibleFrames < 192_000
        }
    }

    @Test func twoPanesKeepTheLanesMinimum() async throws {
        let (model, _, window) = try await open(shown: false)
        await paneSize(window, to: 1300)
        model.toggleIndex()
        #expect(model.leadingPane.width.points == 240, "a first show opens at 240 pt")
        #expect(model.paneMinimum == 720 + 240, "the minimum counts the index")
        model.leadingPane.width = IndexWidth(260)
        model.toggleInspector()
        model.inspectorWidth = InspectorWidth(270)
        #expect(model.paneMinimum == 720 + 260 + 270, "the minimum counts both panes")

        model.dragInspector(.down(x: 0, clicks: 1))
        model.dragInspector(.drag(x: 300))
        model.dragInspector(.up)
        #expect(model.inspectorWidth.points == 320, "the inspector stops at 1300 - 720 - 260")

        model.inspectorWidth = InspectorWidth(270)
        model.dragIndex(.down(x: 260, clicks: 1))
        model.dragIndex(.drag(x: 560))
        model.dragIndex(.up)
        #expect(model.leadingPane.width.points == 310, "the index stops at 1300 - 720 - 270")
        #expect(defaults.double(forKey: IndexWidth.defaultsKey) == 310, "the up saves the width")
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.contentLayoutRect.width == 1300, "no pane widened the window")

        model.dragIndex(.down(x: 0, clicks: 2))
        #expect(model.leadingPane.width == .standard, "a double-click gives 240 pt")
        await model.close()
    }

    /// 40 markers from 250,000, one second apart: the list scrolls, and the head crosses 40 rows.
    func addMarkers(to studio: Studio) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in
            for n in 0..<40 {
                let marker = Marker(
                    id: MarkerID("x\(n)"), name: "Mark \(n)", position: Frames(250_000 + n * 48_000), kind: .marker)
                try session.setMarker(marker)
            }
        }
    }

    /// The counts of the pane, for a test that expects none to change.
    func counts(_ model: SessionWindow, _ table: IndexTableView) -> (bodies: Int, reloads: Int, cells: Int) {
        let source = table.dataSource as? IndexTableSource
        return (model.leadingPane.bodies, table.reloads, source?.cellViews ?? -1)
    }
}
