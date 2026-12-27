import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp

/// Criterion 24: Command-Z in a track name field undoes the typing, not a session edit (P12).
/// The test sends `undo:` along the responder chain from the first responder, the path of the
/// Undo menu item in a key window.
@MainActor struct UndoRoutingTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    @Test func undoInATrackNameFieldUndoesTheTyping() async throws {
        let (model, window) = try await openWithOneTrack()
        let field = try #require(await nameField(in: window))
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.fieldEditor(false, for: field) as? NSTextView)
        editor.insertText("Host", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string != "Track 1")

        #expect(window.firstResponder?.tryToPerform(#selector(UndoRoutingWindow.undo(_:)), with: nil) == true)
        #expect(editor.string == "Track 1")
        #expect(model.studio?.session.tracks.count == 1)
        #expect(window.makeFirstResponder(nil))
        #expect(window.firstResponder?.tryToPerform(#selector(UndoRoutingWindow.undo(_:)), with: nil) == true)
        #expect(model.studio?.session.tracks.count == 0)
        await model.close()
    }

    /// The effects popover has its own window, and `NSWindow` answers `undo:` with an empty
    /// `UndoManager`. With no focus in the popover, the chain starts in the session window.
    @Test func undoInTheEffectsPopoverUndoesTheSession() async throws {
        let (model, _) = try await openWithOneTrack()
        let studio = try #require(model.studio)
        try studio.edit(ripple: false, agent: AgentName(title: "Claude Code", clientName: "claude-code")) {
            s throws(SessionError) in
            try s.setEQ(["t1": TrackEQ.Preset.voice.eq])
        }
        let (controller, panel) = popover(model)
        var slider: EffectSliderView?
        await until("the popover shows its sliders") {
            panel.contentView?.layoutSubtreeIfNeeded()
            slider = TrackFXPopoverTests.views(controller.view).lazy.compactMap { $0 as? EffectSliderView }.first
            return slider != nil
        }
        let undo = NSMenuItem(title: "Undo", action: #selector(UndoRoutingWindow.undo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(UndoRoutingWindow.redo(_:)), keyEquivalent: "Z")
        let views: [(String, NSView?)] = [("a slider", slider), ("the content", controller.view)]
        for (name, view) in views {
            panel.makeFirstResponder(view)
            #expect(try validate(undo, in: panel), "\(name): Undo is on")
            #expect(undo.title == L10n.undoAgent.format("Claude Code"), "\(name): \(undo.title)")
            #expect(panel.firstResponder?.tryToPerform(#selector(UndoRoutingWindow.undo(_:)), with: nil) == true)
            #expect(studio.session.track("t1")?.eq == .flat, "\(name): Undo")
            #expect(try validate(redo, in: panel), "\(name): Redo is on")
            #expect(redo.title == L10n.redoAgent.format("Claude Code"), "\(name): \(redo.title)")
            #expect(panel.firstResponder?.tryToPerform(#selector(UndoRoutingWindow.redo(_:)), with: nil) == true)
            #expect(studio.session.track("t1")?.eq == TrackEQ.Preset.voice.eq, "\(name): Redo")
        }
        panel.close()
        await model.close()
    }

    private func popover(_ model: SessionWindow) -> (FXPopoverController, NSPanel) {
        let controller = FXPopoverController(model: model, track: "t1")
        let panel = NSPanel(contentViewController: controller)
        panel.isReleasedWhenClosed = false
        return (controller, panel)
    }

    /// The state of `item` as the menu gets it: from the first responder of the chain that has the action.
    private func validate(_ item: NSMenuItem, in window: NSWindow) throws -> Bool {
        let action = try #require(item.action)
        let chain = sequence(first: window.firstResponder ?? window, next: \.nextResponder)
        let target = try #require(chain.first { $0.responds(to: action) } as? any NSMenuItemValidation)
        return target.validateMenuItem(item)
    }

    private func openWithOneTrack() async throws -> (SessionWindow, NSWindow) {
        let model = await app.open(try folder.package("undo"))
        let studio = try #require(await model.opened() ? model.studio : nil)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.addTrack("t1", name: "Track 1", layout: .mono)
        }
        return (model, try #require(model.window))
    }

    /// The first editable text field of the window, after SwiftUI draws the track row.
    private func nameField(in window: NSWindow) async -> NSTextField? {
        var found: NSTextField?
        await until("the track row shows its name field") {
            window.contentView?.layoutSubtreeIfNeeded()
            found = window.contentView.flatMap(firstField)
            return found != nil
        }
        return found
    }

    private func firstField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(firstField).first
    }
}
