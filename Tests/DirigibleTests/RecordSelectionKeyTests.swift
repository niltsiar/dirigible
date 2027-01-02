import AppKit
import DirigibleCore
import DirigibleTimeline
import SwiftUI
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Shift-P, the menu of the Transcript tab, and Esc in a real session window (run record-selection, C5, C7, C12).
@Suite(.serialized) @MainActor struct RecordSelectionKeyTests {
    let base: RecordSelectionTests
    var app: AppDelegate { base.words.app }

    init() throws { base = try RecordSelectionTests() }

    /// The Record items of the menu table in an AppKit menu. The app builds its menu from the same table.
    @MainActor private final class RecordMenu: NSObject {
        let menu = NSMenu()
        private let run: @MainActor (TimelineCommand) -> Void

        init(run: @escaping @MainActor (TimelineCommand) -> Void) {
            self.run = run
            super.init()
            for item in TimelineCommand.recordItems {
                let menuItem = NSMenuItem(
                    title: item.title.text, action: #selector(choose(_:)), keyEquivalent: String(item.key.character))
                menuItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(item.modifiers)
                (menuItem.target, menuItem.representedObject) = (self, item.command)
                menu.addItem(menuItem)
            }
        }

        @objc private func choose(_ item: NSMenuItem) {
            if let command = item.representedObject as? TimelineCommand { run(command) }
        }
    }

    /// A made event matches the menu item only with the lower-case letter and the Shift flag.
    private func shiftP(in window: NSWindow, repeated: Bool = false) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "P", charactersIgnoringModifiers: "p", isARepeat: repeated, keyCode: 35))
    }

    /// Gives Shift-P to the window. AppKit gives the key to the focused view first and then to the menu.
    private func press(_ window: NSWindow, repeated: Bool = false) throws {
        let event = try shiftP(in: window, repeated: repeated)
        let record = RecordMenu { app.timeline($0, event: event, in: window) }
        let previous = NSApp.mainMenu
        NSApp.mainMenu = record.menu
        defer { NSApp.mainMenu = previous }
        withExtendedLifetime(record) { window.sendEvent(event) }
    }

    private func escape(_ window: NSWindow) {
        _ = window.firstResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil)
    }

    /// The take that the command started, after its end.
    private func take(_ model: SessionWindow, _ studio: Studio) async throws -> Recording {
        await until("the take starts") { studio.transport == .recording(take: 1) }
        let take = try #require(studio.session.recording)
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        return take
    }

    // MARK: C5

    /// With no key window the key does nothing, and during the take it beeps.
    @Test func shiftPInTheLanesStartsTheTake() async throws {
        let (model, studio, window, view) = try await base.open()
        model.timeline.selection = RecordSelectionTests.second
        try #require(window.makeFirstResponder(view.lanes))
        var beeps = 0
        model.beep = { beeps += 1 }

        app.key = nil
        model.leafCalls = []
        try press(window)
        #expect(model.leafCalls == [])
        app.key = model
        try press(window)
        try #require(model.leafCalls == ["recordSelection"])
        await until("the take starts") { studio.transport == .recording(take: 1) }
        #expect(beeps == 0)
        try press(window)
        await until("the press during the take beeps") { beeps == 1 }

        base.expect(try await take(model, studio), 288_000..<384_000, ["t1"], "the lanes")
        await model.close()
    }

    @Test func shiftPInTheTranscriptStartsTheTake() async throws {
        let (model, studio, window, _) = try await base.open()
        model.showTranscript()
        let pane = try await base.words.base.waitForPane(window)
        pane.setSelectedRange(try base.words.range("Second", "part", in: pane))
        model.leafCalls = []

        try press(window)

        try #require(model.leafCalls == ["recordSelection"])
        base.expect(try await take(model, studio), 288_000..<384_000, ["t1"], "the transcript")
        await model.close()
    }

    @Test func shiftPInATextFieldTypesALetter() async throws {
        let (model, _, window, _) = try await base.open()
        model.timeline.selection = RecordSelectionTests.second
        let editor = try await focusName(in: window)
        model.leafCalls = []

        app.timeline(.recordSelection, event: try shiftP(in: window), in: window)

        #expect(editor.string == "P" && model.leafCalls == [], "the field has \(editor.string)")
        await model.close()
    }

    @Test func aHeldKeyStartsOneTake() async throws {
        let (model, studio, window, _) = try await base.open()
        model.timeline.selection = RecordSelectionTests.second
        model.leafCalls = []

        try press(window)
        for _ in 0..<3 { try press(window, repeated: true) }

        try #require(model.leafCalls == ["recordSelection"])
        _ = try await take(model, studio)
        await model.close()
    }

    // MARK: C7

    @Test func escBeforeTheStartEndsTheTake() async throws {
        let (model, studio, window, view) = try await base.open()
        try #require(window.makeFirstResponder(view.lanes))
        model.timeline.selection = RecordSelectionTests.second
        app.preRollSeconds = 10
        await model.recordSelection()
        try #require(studio.preRollFrame == 288_000)

        try laneMouse(.leftMouseDown, 10, 10, in: view, flags: .shift)
        try laneMouse(.leftMouseDragged, 60, 30, in: view, flags: .shift)
        try #require(view.gesture.isActive && model.timeline.selection != RecordSelectionTests.second)
        escape(window)
        // A stop that Esc started runs before this task.
        await Task {}.value
        #expect(studio.preRollFrame == 288_000, "Esc in a drag ends only the drag")
        #expect(model.timeline.selection == RecordSelectionTests.second)
        try laneMouse(.leftMouseUp, 60, 30, in: view, flags: .shift)

        escape(window)
        await until("the take ends") { studio.transport == .idle }
        #expect(studio.pendingTake == nil && studio.clipIDs(ofTake: 1).isEmpty && !studio.canUndo)
        #expect(model.timeline.selection == RecordSelectionTests.second)

        app.preRollSeconds = 1
        await model.recordSelection()
        let take = try #require(studio.session.recording?.take)
        await until("the range starts") { studio.preRollFrame == nil }
        escape(window)
        await Task {}.value
        #expect(studio.transport == .recording(take: take), "Esc after the start lets the take run")
        #expect(model.timeline.selection == .none)
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    /// The start waits before its save, and then opens the microphone of Host.
    @Test func escWhileTheTakeStartsCancelsTheTake() async throws {
        let (model, studio, window, view) = try await base.open()
        try #require(window.makeFirstResponder(view.lanes))
        model.timeline.selection = RecordSelectionTests.second
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.beforeTakeSave = { await gate.wait() }
        try press(window)
        await until("the start waits") { gate.waiting }

        escape(window)
        escape(window)
        gate.open()

        await until("the take ends") { studio.isIdle && studio.lastTake != nil }
        #expect(studio.lastTake?.isCancelled == true, "the take went on after Esc")
        #expect(studio.pendingTake == nil && studio.clipIDs(ofTake: 1).isEmpty && !studio.canUndo)
        #expect(model.timeline.selection == RecordSelectionTests.second && model.alert == nil)
        await model.close()
    }

    /// The take is live and its start did not return, as with a device that attaches slowly. The clock stays before T.
    @Test func escBeforeTheStartReturnsCancelsTheTake() async throws {
        let (model, studio, window, view) = try await base.open()
        try #require(window.makeFirstResponder(view.lanes))
        model.timeline.selection = RecordSelectionTests.second
        let (gate, now) = (EventGate(), hostNanosNow())
        defer { gate.open() }
        studio.environment.hostNanos = { now }
        studio.environment.afterStart = { await gate.wait() }
        let record = Task { await model.recordSelection() }
        await until("the start waits") { gate.waiting }
        try #require(studio.transport == .recording(take: 1) && !studio.isStarting && model.startsRangeTake)

        escape(window)

        await until("Esc did not stop the take") { studio.transport == .finalizing(take: 1) }
        try #require(studio.transport == .finalizing(take: 1) && gate.waiting)
        gate.open()
        await record.value
        await until("the take ends") { studio.isIdle }
        #expect(studio.lastTake?.isCancelled == true)
        #expect(studio.pendingTake == nil && studio.clipIDs(ofTake: 1).isEmpty && !studio.canUndo)
        #expect(model.timeline.selection == RecordSelectionTests.second && model.alert == nil)
        await model.close()
    }

    @Test func escDuringTheMicrophonePromptStartsNoTake() async throws {
        let (model, studio, window, view) = try await base.open()
        try #require(window.makeFirstResponder(view.lanes))
        model.timeline.selection = RecordSelectionTests.second
        let (prompt, granted) = (EventGate(), OSAllocatedUnfairLock(initialState: false))
        defer { prompt.open() }
        studio.environment.microphoneAccess = { granted.withLock { $0 } ? nil : .notDetermined }
        model.requestMicrophoneAccess = {
            await prompt.wait()
            granted.withLock { $0 = true }
            return true
        }
        let record = Task { await model.recordSelection() }
        await until("the prompt waits") { prompt.waiting }

        escape(window)
        prompt.open()
        await record.value

        #expect(studio.isIdle && studio.lastTake == nil, "the take started after Esc")
        #expect(model.timeline.selection == RecordSelectionTests.second && model.alert == nil)
        #expect(await base.press(model, studio) != nil, "the next press")
        await model.close()
    }

    // MARK: C12

    @Test func theTranscriptMenuRecordsOverTheWords() async throws {
        let (model, studio, window, _) = try await base.open()
        model.showTranscript()
        let pane = try await base.words.base.waitForPane(window)
        pane.setSelectedRange(try base.words.range("Second", "part", in: pane))
        let word = try #require(pane.shown?.text.units.first { $0.frames.lowerBound == 288_000 })
        let point = pane.convert(try base.words.base.point(at: word.text, in: pane), to: nil)
        let click = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))

        let item = try #require(
            pane.menu(for: click)?.items.first { $0.title == L10n.menuRecordSelection.text }, "no item")

        #expect(pane.validateMenuItem(item))
        pane.tryToPerform(try #require(item.action), with: item)
        await until("the take starts") { studio.transport == .recording(take: 1) }
        #expect(!pane.validateMenuItem(item), "the item dims during a take")
        base.expect(try await take(model, studio), 288_000..<384_000, ["t1"], "the menu")
        model.timeline.selection = .none
        #expect(!pane.validateMenuItem(item), "the item dims with no selection")
        await model.close()
    }
}
