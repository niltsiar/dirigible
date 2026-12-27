import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// The empty session and the route menu of a track with no input (ui-shell criterion A22).
@Suite(.serialized) @MainActor struct EmptyStateTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        folder = try TemporaryFolder()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// The views of `type` under `view`, depth first.
    func views<V: NSView>(_ type: V.Type, under view: NSView?) -> [V] {
        guard let view else { return [] }
        return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, under: $0) }
    }

    @Test func anEmptySessionOffersAddTrack() async throws {
        let url = folder.url.appending(path: "empty.dirigible")
        try await Task.detached { try Session.create(at: url, sampleRate: 48_000) }.value
        let model = await app.open(url)
        let studio = try #require(await model.opened() ? model.studio : nil)
        let window = try #require(model.window)
        var button: NSButton?
        // The empty content has one button and the Add Call Tracks menu (B1c), a pop-up button.
        // SwiftUI hosts the button label, so the title is empty.
        let buttons = { views(NSButton.self, under: window.contentView).filter { !($0 is NSPopUpButton) } }
        await until("the empty state shows its Add Track button") {
            window.contentView?.layoutSubtreeIfNeeded()
            button = buttons().first
            return button != nil
        }
        #expect(buttons().count == 1)
        #expect(views(NSPopUpButton.self, under: window.contentView).count == 1, "no Add Call Tracks menu")
        // C6 (ui-polish-chrome): Add Track is the one prominent control, and no control takes Return.
        #expect(try #require(button).bezelColor != nil, "Add Track is not prominent")
        #expect(views(NSPopUpButton.self, under: window.contentView).allSatisfy { $0.bezelColor == nil })
        #expect(views(NSButton.self, under: window.contentView).allSatisfy { $0.keyEquivalent != "\r" })
        model.leafCalls = []
        try #require(button).performClick(nil)

        #expect(studio.session.tracks.count == 1, "the button added no track")
        #expect(model.leafCalls == ["addTrack"], "the button did not go through run(.addTrack)")
        model.leafCalls = nil
        await model.close()
    }
}
