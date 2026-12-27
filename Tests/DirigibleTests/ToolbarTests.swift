import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The toolbar on a real session window (ui-shell criteria A1, A4, A10, A11).
@Suite(.serialized) @MainActor struct ToolbarWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        folder = try TemporaryFolder()
        // The "prefer tabs" preference of the Mac is a shared resource (the tdd skill).
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// A window of an empty package named `name`. The write runs off the main actor.
    func open(_ name: String = "toolbar") async throws -> (SessionWindow, NSWindow, SessionChrome) {
        let url = folder.url.appending(path: "\(name).dirigible")
        try await Task.detached { try Session.create(at: url, sampleRate: 48_000) }.value
        let model = await app.open(url)
        _ = await model.opened()
        return (model, try #require(model.window), try #require(model.chrome))
    }

    /// The identifiers of the items that are in the toolbar, not in the overflow menu (probe P1b).
    func visible(_ chrome: SessionChrome) -> Set<String> {
        Set(chrome.toolbar.visibleItems?.map(\.itemIdentifier.rawValue) ?? [])
    }

    /// A1: an AppKit toolbar that a SwiftUI update does not replace (U3, U4, P1a).
    @Test func theWindowHasTheSessionToolbar() async throws {
        let (model, window, chrome) = try await open()
        let host = try #require(window.contentViewController as? NSHostingController<SessionView>)
        let toolbar = try #require(window.toolbar)

        #expect(toolbar === chrome.toolbar)
        #expect(toolbar.identifier == "dirigible.session")
        #expect(toolbar.allowsUserCustomization && toolbar.autosavesConfiguration)
        #expect(window.toolbarStyle == .unified)
        #expect(window.titleVisibility == .visible)
        #expect(host.sceneBridgingOptions == [])

        let studio = try #require(model.studio)
        model.addTrack()
        // The update reached SwiftUI: the lanes of the new track show.
        await until("the window shows the lanes of the new track") { model.timelineView?.window != nil }
        try #require(studio.session.tracks.count == 1)
        try await Task.sleep(for: .milliseconds(100))

        #expect(window.toolbar === toolbar, "a SwiftUI update replaced the toolbar")
        #expect(window.title == "toolbar")
        await model.close()
    }

    /// V9 (run 2026-10-13-preroll-varispeed): the speed pop-up shows "1×", then the speed in the
    /// accent color, and a pick sets the speed. VoiceOver reads its label and its value. A chrome
    /// turn with no speed change does not change the title.
    @Test func speedPopUpShowsTheSpeed() async throws {
        let (model, _, chrome) = try await open("speed")
        let studio = try #require(model.studio)
        let popUp = try #require(chrome.speedPopUp)
        await until("the pop-up is on after the first chrome turn") { popUp.isEnabled }
        #expect(popUp.titleOfSelectedItem == speedText(.one))
        #expect(popUp.accessibilityLabel() == L10n.menuTransportSpeed.text)
        #expect(popUp.selectedItem?.attributedTitle == nil, "1x has the normal text color")

        await studio.changeSpeed(to: .x150)
        await until("the pop-up shows 1.5") { popUp.titleOfSelectedItem == speedText(.x150) }
        let color = popUp.selectedItem?.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil)
        #expect(color as? NSColor == .controlAccentColor, "another speed has the accent color")
        #expect(popUp.accessibilityValue() as? String == speedSpokenText(.x150))
        let changes = popUp.changes
        for _ in 0..<5 { chrome.update() }
        #expect(popUp.changes == changes, "a turn with no speed change changed the pop-up")

        popUp.selectItem(at: try #require(Speed.allCases.firstIndex(of: .x200)))
        popUp.sendAction(popUp.action, to: popUp.target)
        await until("a pick sets the speed") { studio.speed == .x200 }
        await model.close()
    }

    /// Code gate 1 item 7: the overflow submenu checks the speed of the window, and with no speed
    /// unit the pop-up and each speed item are off. The overflow menu shows a copy of the menu
    /// form, made before the change (Phase 7 on screen: the copy kept 1x after a pick of 1.5x).
    @Test func theOverflowCopyFollowsTheWindow() async throws {
        let (model, _, chrome) = try await open("overflow-copy")
        let studio = try #require(model.studio)
        let item = try #require(
            chrome.toolbar.items.first { $0.itemIdentifier.rawValue == ToolbarItemID.speed.rawValue })
        let copy = try #require(item.menuFormRepresentation?.copy() as? NSMenuItem)
        let submenu = try #require(copy.submenu)
        await studio.changeSpeed(to: .x150)
        chrome.update()
        submenu.update()
        let checked = submenu.items.filter { $0.state == .on }.map(\.tag)
        #expect(checked == [Speed.x150.rawValue], "the copy checks another speed")
        studio.environment.speedUnit = { nil }
        chrome.update()
        submenu.update()
        #expect(chrome.speedPopUp?.isEnabled == false)
        #expect(submenu.items.allSatisfy { !$0.isEnabled }, "an overflow speed item is on")
        await model.close()
    }
}
