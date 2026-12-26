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
        await model.close()
    }

    /// The control: with no text field focused, Undo undoes the add track.
    @Test func undoWithNoFieldFocusedUndoesTheSessionEdit() async throws {
        let (model, window) = try await openWithOneTrack()
        #expect(window.makeFirstResponder(nil))
        #expect(window.firstResponder?.tryToPerform(#selector(UndoRoutingWindow.undo(_:)), with: nil) == true)
        #expect(model.studio?.session.tracks.count == 0)
        await model.close()
    }

    /// C11: after an agent edit, Undo names the agent; after its undo, Redo names it. A user edit
    /// gives the plain titles, and an agent with no valid name gives "Agent".
    @Test func undoTitleNamesTheAgent() async throws {
        let (model, window) = try await openWithOneTrack()
        #expect(window.makeFirstResponder(nil))
        let studio = try #require(model.studio)
        let undo = NSMenuItem(title: "Undo", action: #selector(UndoRoutingWindow.undo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(UndoRoutingWindow.redo(_:)), keyEquivalent: "Z")
        let plain = (UndoManager().undoMenuItemTitle, UndoManager().redoMenuItemTitle)
        // As the SwiftUI items of the Edit menu: their own label, which VoiceOver reads in place of
        // the title.
        undo.setAccessibilityLabel("Undo")
        redo.setAccessibilityLabel("Redo")
        func spoken(_ item: NSMenuItem) -> Comment { "C11: VoiceOver gets \(item.accessibilityLabel() ?? "nil")" }

        try studio.edit(ripple: false, agent: AgentName(title: "Claude Code", clientName: "claude-code")) {
            s throws(SessionError) in
            try s.renameTrack("t1", to: "Host")
        }
        #expect(window.validateMenuItem(undo))
        #expect(undo.title == L10n.undoAgent.format("Claude Code"), "C11: \(undo.title)")
        #expect(undo.accessibilityLabel() == undo.title, spoken(undo))
        try studio.undo()
        #expect(window.validateMenuItem(redo))
        #expect(redo.title == L10n.redoAgent.format("Claude Code"))
        #expect(redo.accessibilityLabel() == redo.title, spoken(redo))
        #expect(window.validateMenuItem(undo))
        #expect(undo.title == plain.0, "the add track of the user")
        #expect(undo.accessibilityLabel() == plain.0, spoken(undo))

        try studio.edit(ripple: false, agent: AgentName(title: nil, clientName: "\n")) { s throws(SessionError) in
            try s.renameTrack("t1", to: "Guest")
        }
        #expect(window.validateMenuItem(undo))
        #expect(undo.title == L10n.undoAgentUnnamed.text)
        #expect(!window.validateMenuItem(redo))
        #expect(redo.title == plain.1)
        await model.close()
    }

    /// Decision 0075 (C12): after a session import, Undo and Redo name it; after another edit the
    /// plain titles return.
    @Test func undoTitleNamesTheImportSession() async throws {
        let (model, window) = try await openWithOneTrack()
        #expect(window.makeFirstResponder(nil))
        let studio = try #require(model.studio)
        let parent = folder.url.appending(path: "source")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let source = try await timelinePackage(in: parent, tracks: 1, seconds: 1, audio: true)
        FileManager.default.createFile(atPath: source.appending(path: ".lock").path, contents: nil)
        let undo = NSMenuItem(title: "Undo", action: #selector(UndoRoutingWindow.undo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(UndoRoutingWindow.redo(_:)), keyEquivalent: "Z")
        let plain = UndoManager().undoMenuItemTitle

        _ = try await studio.importSession(source, markers: false) { _ in }
        #expect(window.validateMenuItem(undo))
        #expect(undo.title == L10n.undoImportSession.text && undo.accessibilityLabel() == undo.title, "\(undo.title)")
        try studio.undo()
        #expect(window.validateMenuItem(redo))
        #expect(redo.title == L10n.redoImportSession.text, "\(redo.title)")
        try studio.redo()
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t1", to: "Host") }
        #expect(window.validateMenuItem(undo))
        #expect(undo.title == plain, "\(undo.title)")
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

    /// The end of a field edit and a focused slider that goes away leave the popover window as its own first
    /// responder, and the content takes the focus. A click in the lanes keeps the focus in the lanes.
    @Test func undoWorksAfterTheFocusedControlOfTheEffectsPopoverGoesAway() async throws {
        let (model, window) = try await openWithOneTrack()
        let (controller, panel) = popover(model)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        controller.view.addSubview(field)
        let undo = NSMenuItem(title: "Undo", action: #selector(UndoRoutingWindow.undo(_:)), keyEquivalent: "z")
        try #require(window.makeFirstResponder(nil))
        controller.holdFocus(beside: window)
        let losses: [(String, () -> Void)] = [
            ("the end of an edit", { panel.makeFirstResponder(nil) }),
            ("a control that goes away", { field.removeFromSuperview() }),
        ]
        for (name, lose) in losses {
            try #require(panel.makeFirstResponder(field))
            lose()
            await until("\(name): the content has the focus") { panel.firstResponder === controller.view }
            #expect(try validate(undo, in: panel), "\(name): Undo is on")
        }

        try #require(window.makeFirstResponder(model.timelineView?.lanes))
        panel.makeFirstResponder(nil)
        for _ in 0..<20 { await Task.yield() }
        #expect(panel.firstResponder === panel, "the lanes keep the focus")
        panel.close()
        await model.close()
    }

    /// The control: a text of the popover keeps its own undo, and the session does not change.
    @Test func undoInATextOfTheEffectsPopoverUndoesTheTyping() async throws {
        let (model, _) = try await openWithOneTrack()
        let (controller, panel) = popover(model)
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        text.allowsUndo = true
        controller.view.addSubview(text)
        #expect(panel.makeFirstResponder(text))
        text.insertText("3000", replacementRange: NSRange(location: NSNotFound, length: 0))
        let undo = NSMenuItem(title: "Undo", action: #selector(UndoRoutingWindow.undo(_:)), keyEquivalent: "z")

        #expect(try validate(undo, in: panel))
        #expect(text.tryToPerform(#selector(UndoRoutingWindow.undo(_:)), with: nil))
        #expect(text.string == "" && model.studio?.session.tracks.count == 1, "the typing: \(text.string)")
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

    @Test func aTextViewIsTheTextTargetAndAnythingElseTheSession() {
        #expect(undoTarget(firstResponder: NSTextView()) == .text)
        #expect(undoTarget(firstResponder: nil) == .session)
        #expect(undoTarget(firstResponder: NSWindow()) == .session)
    }

    /// The read-only text of the Transcript tab is no text for the keys: Command-Z undoes the session.
    @Test func theTranscriptTextIsTheSessionTarget() {
        #expect(undoTarget(firstResponder: TranscriptTextView(usingTextLayoutManager: true)) == .session)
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
