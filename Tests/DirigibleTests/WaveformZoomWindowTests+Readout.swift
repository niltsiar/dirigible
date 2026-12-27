import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The readout of the range in the ruler band over the track headers, the menu of the ranges, and the
/// double click on the scale strip.
extension WaveformZoomWindowTests {
    func rightClick(_ view: NSView, in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: view.convert(NSPoint(x: 5, y: 5), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    /// A choice sets the range of this window only, draws the lanes once, and says it. A choice of the
    /// current range gives no draw and no post. Reset goes to the app default.
    @Test func theRangeMenuSetsTheRange() async throws {
        let (first, _, window, view) = try await open()
        let other = folder.url.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let (second, _, _, _) = try await openLanes(
            app, try await timelinePackage(in: other, tracks: 2, seconds: 20, audio: true))
        let heard = OSAllocatedUnfairLock(initialState: [String]())
        try #require(first.chrome).announce = { text, _ in heard.withLock { $0.append(text) } }

        let strip = view.headers.strip
        let menu = try #require(strip.menu(for: try rightClick(strip, in: window)))
        drawNow(window)
        let draws = view.lanes.draws
        menu.performActionForItem(at: menu.indexOfItem(withTag: 84))
        #expect(await shows(.db84, view, window))
        drawNow(window)
        #expect(view.lanes.draws == draws + 1, "the choice drew \(view.lanes.draws - draws) times")
        #expect(heard.withLock { $0 } == [waveformAnnouncement(.db84)])
        #expect(second.timeline.waveformRange == .db60, "the other window keeps its range")

        let again = try #require(strip.menu(for: try rightClick(strip, in: window)))
        again.performActionForItem(at: again.indexOfItem(withTag: 84))
        drawNow(window)
        #expect(
            view.lanes.draws == draws + 1 && heard.withLock { $0 }.count == 1, "the current range: no draw, no post")

        let reset = try #require(strip.menu(for: try rightClick(strip, in: window)))
        reset.performActionForItem(at: reset.items.count - 1)
        #expect(await shows(.db60, view, window))
        #expect(heard.withLock { $0 } == [waveformAnnouncement(.db84), waveformAnnouncement(.db60)])
        app.waveformRangeDefault = .db96
        first.run(.waveformZoomReset)
        #expect(first.timeline.waveformRange == .db96, "Reset Waveform Zoom goes to the app default")
        for model in [first, second] { await model.close() }
    }
}
