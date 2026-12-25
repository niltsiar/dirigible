import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Grid item of the session toolbar (run 2026-12-06-ui-polish-release-8 C9). A test never
/// inserts the item into a live toolbar: the toolbar saves its layout under one identifier for
/// all windows and all tests. A copy from the palette has the state of its window when it is made.
extension ToolbarCommandTests {
    /// A second window of `app` on its own package.
    func openSecond() async throws -> (SessionWindow, SessionChrome) {
        let place = folder.url.appending(path: "second")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = try await timelinePackage(in: place, tracks: 2, seconds: 10)
        let (model, _, _, _) = try await openLanes(app, url)
        let chrome = try #require(model.chrome)
        await until("the toolbar has its items") { chrome.time != nil }
        return (model, chrome)
    }

    /// A new palette copy of the Grid item, with the state of the window now.
    func gridButton(_ chrome: SessionChrome) throws -> NSButton {
        try #require(try item(.grid, chrome).view as? NSButton)
    }

    /// A click on the Grid item toggles the grid preference, and each window shows or hides its
    /// lines: grid off then on, on then off. A click during a take toggles it too, and Monitor
    /// stays as it was.
    @Test func aGridClickTogglesTheGridInEachWindow() async throws {
        let (first, studio, _, chrome) = try await open()
        let (second, otherChrome) = try await openSecond()
        func shown(_ model: SessionWindow) -> Bool { model.timelineView?.lanes.grid.isHidden == false }
        try #require(!app.showsGrid)
        #expect(!shown(first) && !shown(second))

        try await click(.grid, chrome)
        #expect(app.showsGrid && first.showsGrid && second.showsGrid)
        #expect(shown(first) && shown(second), "each window shows the lines")

        try await click(.grid, otherChrome)
        #expect(!app.showsGrid)
        #expect(!shown(first) && !shown(second), "each window hides the lines")

        first.armed = ["t1"]
        await first.record()
        try #require(first.canStop)
        await hal.feed(seconds: 0.2)
        let monitoring = first.monitoring
        try await click(.grid, chrome)
        #expect(app.showsGrid && shown(first), "a click during a take toggles the grid")
        #expect(first.monitoring == monitoring, "a Grid click toggled Monitor")
        first.run(.stop)
        await until("the take ends") { studio.transport == .idle }
        #expect(FileManager.default.fileExists(atPath: second.url.path), "the open window has no package on disk")
        await first.close()
        await second.close()
    }

    /// Shift-G and the menu item change the on state of the item in each window, and a click on
    /// the item shows the state of the window, not the flip of the button.
    @Test func theGridItemFollowsShiftG() async throws {
        let (first, _, window, chrome) = try await open()
        let (second, otherChrome) = try await openSecond()
        func on(_ chrome: SessionChrome) throws -> Bool { try gridButton(chrome).state == .on }
        #expect(try !on(chrome) && !on(otherChrome))
        #expect(!ChromeState(model: first).on.contains(.grid) && ChromeState(model: first).enabled.contains(.grid))

        app.toggleGrid(event: try shiftG(in: window), in: window)
        #expect(try on(chrome) && on(otherChrome), "Shift-G turns the item on in each window")
        #expect(ChromeState(model: first).on.contains(.grid) && ChromeState(model: second).on.contains(.grid))

        app.toggleGrid(event: nil, in: nil)
        #expect(try !on(chrome) && !on(otherChrome), "the menu item turns the item off in each window")
        await first.close()
        await second.close()
    }
}
