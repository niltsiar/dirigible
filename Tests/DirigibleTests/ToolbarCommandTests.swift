import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The menu side of the toolbar (ui-shell criteria A5, A6, A8): each item is a menu item with a
/// key, and the palette label, the key in the tooltip, and the action come from that item.
struct ToolbarMenuTests {
    /// The key of each toolbar item as its tooltip shows it.
    static let keys: [ToolbarItemID: String] = [
        .addTrack: "⌥⌘N", .monitor: "⇧⌘M", .stop: "⌘.", .play: "key.space", .record: "⌘R", .start: "↖",
        .end: "↘", .split: "⌘B", .cut: "⌘X", .copy: "⌘C", .paste: "⌘V", .delete: "⌫", .zoomOut: "⌘-",
        .zoomIn: "⌘+", .zoomToSession: "⌘0", .export: "⌘E", .inspector: "⌥⌘I", .snap: "N", .preRoll: "P",
        .index: "⇧⌘2", .grid: "⇧G",
    ]
}

/// The toolbar items on a real session window (ui-shell criteria A5, A7, A8).
@Suite(.serialized) @MainActor struct ToolbarCommandTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws {
        folder = try TemporaryFolder()
        NSWindow.allowsAutomaticWindowTabbing = false
        app.chooseExport = { _, _, _, _, _, _, done in done(nil) }
    }

    /// A window of 2 tracks on channel 1 of `duo`, each with a 10 s clip, the counting HAL, and
    /// the offline Player, as the key window of `app`.
    func open() async throws -> (SessionWindow, Studio, NSWindow, SessionChrome) {
        let url = try await timelinePackage(in: folder.url, tracks: 2, seconds: 10, audio: true, device: "duo")
        let (model, studio, window, _) = try await openLanes(app, url)
        studio.environment = hal.environment
        let chrome = try #require(model.chrome)
        await until("the toolbar has its items") { chrome.time != nil }
        return (model, studio, window, chrome)
    }

    /// The item of `id`: the toolbar copy, or a palette copy for a palette-only item.
    func item(_ id: ToolbarItemID, _ chrome: SessionChrome) throws -> NSToolbarItem {
        if let item = chrome.toolbar.items.first(where: { $0.itemIdentifier == id.identifier }) { return item }
        return try #require(
            chrome.toolbar(chrome.toolbar, itemForItemIdentifier: id.identifier, willBeInsertedIntoToolbar: false))
    }

    /// A click on the item: the button of a push-on item, else the item action. A disabled button
    /// takes no click, and the loop turn that enables it can come late in a full run: wait for it.
    func click(_ id: ToolbarItemID, _ chrome: SessionChrome) async throws {
        let item = try item(id, chrome)
        guard let button = item.view as? NSButton else { return chrome.runItem(item) }
        await until("\(id) is enabled") { button.isEnabled }
        button.performClick(nil)
    }

    /// A5: Add Track adds a track, Zoom In halves the frames per point, Input Levels sets the
    /// toggle, and Cut from the palette removes the selected range, or the selected text of a
    /// focused name field (the responder chain, 0018 E3).
    @Test func aToolbarClickRunsItsMenuCommand() async throws {
        let (model, studio, window, chrome) = try await open()
        try await click(.addTrack, chrome)
        #expect(studio.session.tracks.count == 3)

        let view = try #require(model.timelineView)
        let zoom = view.framesPerPoint
        try await click(.zoomIn, chrome)
        #expect(abs(view.framesPerPoint - zoom / 2) < 0.001, "\(view.framesPerPoint) after \(zoom)")

        try await click(.monitor, chrome)
        #expect(model.monitoring)
        try await click(.monitor, chrome)
        #expect(!model.monitoring)

        model.timeline.marks = Marks(inPoint: 0, outPoint: 24_000, tracks: ["t1"])
        try await click(.cut, chrome)
        // Cut closes the gap (decision 0037): the clip starts at 0 and is 24 000 frames shorter.
        let first = studio.session.track("t1")?.clips.first
        #expect(first?.start == 0 && first?.length == 456_000, "Cut removed no range: \(String(describing: first))")

        let editor = try await focusName(in: window)
        editor.selectAll(nil)
        let session = studio.session
        try await click(.cut, chrome)
        #expect(editor.string == "", "Cut left the text \(editor.string)")
        #expect(studio.session == session, "Cut changed the session with a focused field")
        await model.close()
    }

    /// A7: Stop ends a take, and the take stays in the session.
    @Test func stopEndsATakeAndKeepsIt() async throws {
        let (model, studio, _, _) = try await open()
        // Both tracks use channel 1 of duo: one take track.
        model.armed = ["t1"]
        await model.record()
        try #require(model.canStop)
        await hal.feed(seconds: 0.2)
        #expect(model.shown.isRunning)

        model.run(.stop)

        await until("the take ends") { studio.transport == .idle }
        #expect(studio.session.tracks.flatMap(\.clips).contains { $0.id.rawValue.hasPrefix("take1") }, "no take clip")
        #expect(studio.pendingTake == nil)
        await until("Stop goes off") { !model.shown.isRunning }
        await model.close()
    }

    /// A8: customization, the palette-only items, the labels (12 characters or fewer in both
    /// tables), the palette labels from the menu tables, the tooltips with the key, and the
    /// possible labels of the current locale.
    @Test func theToolbarCanBeCustomized() async throws {
        let (model, _, _, chrome) = try await open()
        let toolbar = chrome.toolbar
        #expect(toolbar.allowsUserCustomization && toolbar.autosavesConfiguration)
        let allowed = Set(chrome.toolbarAllowedItemIdentifiers(toolbar).map(\.rawValue))
        let defaults = Set(chrome.toolbarDefaultItemIdentifiers(toolbar).map(\.rawValue))
        #expect(
            allowed
                == Set(ToolbarItemID.allCases.map(\.rawValue) + ["NSToolbarSpaceItem", "NSToolbarFlexibleSpaceItem"]))
        #expect(
            allowed.subtracting(defaults) == [
                "edit.cut", "edit.copy", "edit.paste", "transport.end", "transport.pre.roll", "view.grid",
            ])

        let tables = (en: try stringsTable("en"), es: try stringsTable("es"))
        for id in ToolbarItemID.allCases {
            let item = try item(id, chrome)
            for table in [tables.en, tables.es] {
                let label = try #require(table[id.label.rawValue])
                #expect(label.count <= 12, "label of \(id): \(label)")
            }
            #expect(item.label == id.label.text)
            #expect(item.possibleLabels == [id.label.text])
            guard let command = id.command else { continue }
            #expect(item.paletteLabel == command.menuItem.title.text, "palette label of \(id)")
            // The Sidebar item names no key (`BinsSegmentTests.theToolbarItemNamesTheSidebar`).
            if id == .index { continue }
            let key = try #require(Self.keys(id))
            #expect(item.toolTip == toolbarTooltip(command), "tooltip of \(id)")
            // The test process has no app tables, so the format comes from each table.
            for table in [tables.en, tables.es] {
                let format = try #require(table[tooltipKey(command).rawValue])
                let (tooltip, short) = (
                    toolbarTooltip(command, format: format), "\(command.menuItem.title.text) (\(key))"
                )
                // Only the zoom items add a sentence.
                let zoom = tooltipKey(command) == .toolbarTooltipZoom
                // The Record tag also names Record with Pre-roll.
                let record = tooltipKey(command) == .toolbarTooltipRecord
                #expect(
                    zoom ? tooltip.hasPrefix(short + ". ") : record ? tooltip.hasPrefix(short + " ") : tooltip == short,
                    "tooltip of \(id): \(tooltip)")
            }
        }
        await model.close()
    }

    static func keys(_ id: ToolbarItemID) -> String? {
        ToolbarMenuTests.keys[id].map { $0 == "key.space" ? L10n.keySpace.text : $0 }
    }
}
