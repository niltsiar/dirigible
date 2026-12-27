import AppKit
import DirigibleCore
import DirigibleTimeline
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Edit-commands criteria 12 and 14: the keys of the menu items, and the keys that a focused text
/// field keeps.
@Suite(.serialized) @MainActor struct EditKeyTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// Criterion 14: Backspace deletes one character of a focused field, and the session and the
    /// Marks stay. Control: with no forward, delete: removes no character (probe E4c).
    @Test func backspaceGoesToAFocusedField() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        let marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        model.timeline.marks = marks
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        let session = studio.session

        app.timeline(.delete, event: key(.keyDown, "\u{7F}", code: 51, in: window), in: window)

        #expect(editor.string == "T")
        #expect(studio.session == session && model.timeline.marks == marks)
        await model.close()
    }

    /// Criterion 14: Command-Left and Command-Right move the caret of a focused field, and Command-B
    /// goes there too; the session, the playhead, and the Marks stay. Control: with no forward, the
    /// caret stays, Split cuts t1, and Nudge Right moves c1.
    @Test func cmdArrowsAndCmdBGoToAFocusedField() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        await studio.perform(.seek(.frame(96_000)))
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        let (session, playhead) = (studio.session, studio.playhead)
        let arrows: [(TimelineCommand, UInt16, String, Int)] = [
            (.nudgeLeft, 123, "\u{F702}", 0), (.nudgeRight, 124, "\u{F703}", 2),
        ]

        for (command, code, characters, caret) in arrows {
            model.timeline.marks = Marks(inPoint: 0, outPoint: 2_880_000, tracks: ["t1"])
            app.timeline(command, event: commandKey(characters, code: code, in: window), in: window)
            #expect(editor.selectedRange() == NSRange(location: caret, length: 0), "\(command)")
        }
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        app.timeline(.split, event: commandKey("b", code: 11, in: window), in: window)

        #expect(studio.session == session && studio.playhead == playhead)
        #expect(model.timeline.marks == Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"]))
        await model.close()
    }

    /// C16 (UQ5 b): with a name field focused, the key of Replace, of Paste to Fill Selection, or of
    /// Duplicate goes to the field first. The session, the playhead, and the Marks stay, and so does
    /// the text. Control: with no forward, the command edits the session.
    func aFocusedFieldTakes(
        _ command: TimelineCommand, flags: NSEvent.ModifierFlags, key: String = "v", code: UInt16 = 9
    ) async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        model.run(.copy)
        try #require(model.clipboard != nil)
        let marks = Marks(inPoint: 96_000, outPoint: 192_000, tracks: ["t2"])
        model.timeline.marks = marks
        await studio.perform(.seek(.frame(24_000)))
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        let (session, playhead, text) = (studio.session, studio.playhead, editor.string)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))

        app.timeline(command, event: event, in: window)

        #expect(studio.session == session && studio.playhead == playhead && !studio.canUndo)
        #expect(model.timeline.marks == marks && model.importJob == nil)
        #expect(editor.string == text && window.firstResponder === editor)
        await model.close()
    }

    @Test func fillKeyGoesToAFocusedField() async throws {
        try await aFocusedFieldTakes(.fill, flags: [.command, .option])
    }

    @Test func duplicateKeyGoesToAFocusedField() async throws {
        try await aFocusedFieldTakes(.duplicate, flags: .command, key: "d", code: 2)
    }

    /// Criterion 14: with a name field focused, the marker keys change no marker, no playhead, and
    /// no rename state. Control: with no
    /// forward, each command runs (a new marker, a moved or deleted m1, the rename state, or the
    /// current marker of Next and Previous).
    @Test(.tags(.goodTest)) func markerKeysGoToAFocusedField() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m1", name: "One", position: 48_000, kind: .marker))
            try s.setMarker(Marker(id: "m2", name: "Two", position: 96_000, kind: .marker))
        }
        await studio.perform(.seek(.frame(72_000)))
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let (session, playhead) = (studio.session, studio.playhead)
        let returnKey = { (flags: NSEvent.ModifierFlags) in
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36)!
        }
        let keys: [(TimelineCommand, NSEvent)] = [
            (.nextMarker, key(.keyDown, "\u{F72D}", code: 121, in: window)),
            (.previousMarker, key(.keyDown, "\u{F72C}", code: 116, in: window)),
            (.addMarker, returnKey(.command)), (.addChapter, returnKey([.command, .shift])),
            (.markerInfo, returnKey(.shift)), (.moveMarker, returnKey([.command, .option])),
            (.deleteMarker, commandKey("\u{7F}", code: 51, in: window)),
        ]

        for (command, event) in keys {
            model.timeline.marker = command == .nextMarker || command == .previousMarker ? nil : "m1"
            app.timeline(command, event: event, in: window)
            #expect(
                model.timeline.marker == (command == .nextMarker || command == .previousMarker ? nil : "m1"),
                "\(command)")
            #expect(model.inspectorTab != .marker, "\(command)")
        }

        #expect(studio.session == session && studio.playhead == playhead)
        // Shift-Return ends the edit and selects the text; Command-Backspace deletes it. So both
        // keys reached the field.
        #expect(window.firstResponder === editor && editor.string == "")
        await model.close()
    }

    /// Criterion 14: with a name field focused, Option-Command-Backspace and Shift-Command-R change
    /// no track and reveal nothing. Control: with no forward, t1 goes, and the reveal gets f1.
    /// The session check comes before the wait: a remove is synchronous, and an end of the edit
    /// during the wait saves the typed name, as designed.
    @Test func removeTrackAndShowInFinderKeysGoToAFocusedField() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60, audio: true))
        var revealed = 0
        app.reveal = { _ in revealed += 1 }
        model.timeline.marks = Marks(tracks: ["t1"])
        let editor = try await focusName(in: window)
        let session = studio.session

        app.timeline(.removeTrack, event: commandKey("\u{7F}", code: 51, in: window), in: window)
        app.timeline(.showInFinder, event: commandKey("R", code: 15, in: window), in: window)

        #expect(studio.session == session)
        #expect(editor.string == "")
        // A reveal reads the disk off the main actor first; give a wrong one the time to arrive.
        try await Task.sleep(for: .milliseconds(100))
        #expect(revealed == 0)
        await model.close()
    }

    /// C11 (the K1 method of decision 0025): an AppKit menu with the keys of the gain point items
    /// takes Option-K, and Option-; and Option-' on the US layout and on the Spanish layout, where
    /// ";" is Shift-comma and "'" is the key right of 0. On screen, the automatic key localization
    /// moves a punctuation key, so each item keeps the typed character.
    @Test func theGainPointKeysReachTheirItemsOnTheUSAndTheSpanishLayouts() {
        // A menu item sends its action through NSApp, and NSApp stays nil until something makes it.
        _ = NSApplication.shared
        let menu = NSMenu()
        var fired: [String] = []
        final class Target: NSObject {
            var action: (String) -> Void = { _ in }
            @objc func fire(_ item: NSMenuItem) { action(item.title) }
        }
        let target = Target()
        target.action = { fired.append($0) }
        let items =
            TimelineCommand.editItems.filter { $0.command == .addGainPoint } + TimelineCommand.gainPointSeekItems
        for item in items {
            let menuItem = NSMenuItem(
                title: "\(item.command)", action: #selector(Target.fire(_:)), keyEquivalent: String(item.key.character))
            menuItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(item.modifiers)
            menuItem.target = target
            menu.addItem(menuItem)
        }
        func chord(_ characters: String, _ flags: NSEvent.ModifierFlags, code: UInt16) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }

        #expect(menu.performKeyEquivalent(with: chord("k", .option, code: 40)), "Option-K")
        #expect(menu.performKeyEquivalent(with: chord(";", .option, code: 41)), "the US Option-;")
        #expect(menu.performKeyEquivalent(with: chord("'", .option, code: 39)), "the US Option-'")
        #expect(
            menu.performKeyEquivalent(with: chord(";", [.option, .shift], code: 43)), "the Spanish Option-Shift-comma")
        #expect(menu.performKeyEquivalent(with: chord("'", .option, code: 27)), "the Spanish Option-'")
        #expect(
            items.allSatisfy { "\($0.command.keyLocalization)" == "\(KeyboardShortcut.Localization.custom)" },
            "the menu keeps the typed characters")
        #expect(
            fired == ["addGainPoint", "previousGainPoint", "nextGainPoint", "previousGainPoint", "nextGainPoint"],
            "each chord reaches its item: \(fired)")
    }
}
