import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run ui-polish criteria C14 to C16e and C18: a click on a track header selects its track, and a
/// double-click on the name, Return, or the Rename action renames it. The events go to the hit view
/// of the frame view, as `NSWindow.sendEvent` sends them in a key window.
@Suite(.serialized) @MainActor struct HeaderClickTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// A session window with the tracks t1 to t`tracks`, each with a clip of 20 s from 0.
    func open(tracks: Int = 2) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        try await openLanes(app, try await timelinePackage(in: folder.url, tracks: tracks, seconds: 20))
    }

    /// A click at the window point `point`: `clicks` mouse-downs and mouse-ups with click counts 1
    /// to `clicks`. It returns the hit view of the first mouse-down.
    @discardableResult func click(_ point: NSPoint, clicks: Int = 1, in window: NSWindow) throws -> NSView {
        drawNow(window)
        let hit = try #require(window.contentView?.superview?.hitTest(point))
        func event(_ type: NSEvent.EventType, _ count: Int) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: count, pressure: 1))
        }
        for count in 1...clicks {
            hit.mouseDown(with: try event(.leftMouseDown, count))
            hit.mouseUp(with: try event(.leftMouseUp, count))
        }
        drawNow(window)
        return hit
    }

    /// The window point at the row x `x` and the middle height of header row `row`.
    func rowPoint(_ row: Int, x: Double = 4, in view: TimelineScrollView) throws -> NSPoint {
        let laneHeight = try #require(view.lanes.inputs?.laneHeight)
        return view.headers.host.convert(NSPoint(x: x, y: (Double(row) + 0.5) * laneHeight), to: nil)
    }

    /// The name fields of the rows, top to bottom.
    func nameFields(_ view: TimelineScrollView) -> [NSTextField] {
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap(fields)
        }
        return fields(view.headers.host).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
    }

    /// The window point at the middle of the name field of row `row`. The layout runs first: the
    /// rows of a new window can still change their height, and a point from an old frame hit the
    /// row background.
    func namePoint(_ row: Int, in view: TimelineScrollView) throws -> NSPoint {
        view.window?.contentView?.layoutSubtreeIfNeeded()
        let fields = nameFields(view)
        try #require(fields.count > row, "a name field in row \(row)")
        let frame = fields[row].convert(fields[row].bounds, to: nil)
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    /// True when the name field of row `row` has the text focus.
    func editsName(_ row: Int, in view: TimelineScrollView) -> Bool {
        let fields = nameFields(view)
        guard fields.count > row, let editor = view.window?.firstResponder as? NSTextView else { return false }
        return editor.delegate === fields[row]
    }

    /// C15: a header click with a focused name field commits the typed name and ends the focus.
    @Test func aHeaderClickCommitsTheName() async throws {
        let (model, studio, window, view) = try await open()
        let editor = try await focusName(in: window)
        editor.selectAll(nil)
        editor.insertText("Guest", replacementRange: editor.selectedRange())
        await until("the typed name is a draft") { model.drafts["t1"] == "Guest" }

        try click(try rowPoint(1, in: view), in: window)

        #expect(studio.session.track("t1")?.name == "Guest", "the click commits the name")
        #expect(window.firstResponder !== editor, "the click ends the focus")
        #expect(model.timeline.selection == .range(Marks(tracks: ["t2"])))
        // The end of the edit writes the text of the field to its draft. A commit before it left
        // the old name as a draft, and the next commit gave the old name back.
        try await Task.sleep(for: .milliseconds(100))
        drawNow(window)
        model.commitDrafts()
        #expect(studio.session.track("t1")?.name == "Guest", "a later commit keeps the name")
        await model.close()
    }

    /// C16 and C16c: a range drag over the same lane runs no header body and no row body; a click
    /// from t1 to t2 runs 2 row bodies or fewer.
    @Test(.tags(.goodTest)) func aRangeDragRunsNoRowBody() async throws {
        let (model, _, window, view) = try await open()
        let laneHeight = try #require(view.lanes.inputs?.laneHeight)
        // The lower part of the clip box is the range zone.
        let y = laneHeight * 0.9
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 100, y: y), in: view))
        /// One drag event, and the SwiftUI update of the pane that it causes.
        func drag(_ x: Double) async throws {
            let updates = view.updates
            view.lanes.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: x, y: y), in: view))
            await until("the pane updates") {
                window.contentView?.layoutSubtreeIfNeeded()
                return view.updates > updates
            }
        }
        try await drag(110)
        try #require(model.timeline.selection.headerTracks(in: try #require(model.studio).session) == ["t1"])
        model.headerRuns = (0, 0)
        for n in 1...10 { try await drag(110 + Double(n) * 10) }
        drawNow(window)
        #expect(model.headerRuns.headers == 0, "no header body during the drag: \(model.headerRuns.headers)")
        #expect(model.headerRuns.rows == 0, "no row body during the drag: \(model.headerRuns.rows)")
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 210, y: y), in: view))

        model.headerRuns.rows = 0
        try click(try rowPoint(1, in: view), in: window)
        await until("the rows show the click") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.headerRuns.rows > 0
        }
        #expect(model.headerRuns.rows <= 2, "a click runs \(model.headerRuns.rows) row bodies")
        await model.close()
    }

    /// C16e: Track > Rename Track (Return) focuses the name of the selected track. With no track or
    /// a clip set, it beeps. The commit ends the rename, so a later click on the name selects.
    @Test func returnRenamesTheSelectedTrack() async throws {
        let (model, studio, window, view) = try await open()
        let item = try #require(TimelineCommand.trackItems.first { $0.command == .renameTrack })
        #expect(item.key == .return && item.modifiers == [] && TimelineCommand.renameTrack.forwardsKey)
        var beeps = 0
        model.beep = { beeps += 1 }
        model.run(.renameTrack)
        model.timeline.selection = .clips(try #require(ClipSet(["c1"])))
        model.run(.renameTrack)
        #expect(beeps == 2 && model.renamingTrack == nil, "no track and a clip set beep")

        model.timeline.selection = .range(Marks(tracks: ["t2"]))
        model.run(.renameTrack)
        #expect(model.renamingTrack == "t2")
        await until("Return focuses the name field") { editsName(1, in: view) }
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("Host", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        #expect(studio.session.track("t2")?.name == "Host" && model.renamingTrack == nil, "Return commits")
        // Return ends the rename: a later key goes to the lanes, not to the name (code gate 1 item 1).
        #expect(window.firstResponder === view.lanes, "Return gives the focus to the lanes")
        try click(try namePoint(1, in: view), in: window)
        #expect(!editsName(1, in: view), "after the commit a click gives no text focus")
        #expect(model.timeline.selection == .range(Marks(tracks: ["t2"])))
        try click(try namePoint(0, in: view), clicks: 2, in: window)
        #expect(model.renamingTrack == "t1", "a double-click renames")
        await model.close()
    }

    /// C4: Esc in a track name keeps the saved name, makes no undo entry, and gives the lanes the focus.
    @Test func escapeDropsTheTypedName() async throws {
        let (model, studio, window, view) = try await open()
        model.startRename("t2")
        await until("the name field has the focus") { editsName(1, in: view) }
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("Guest", replacementRange: editor.selectedRange())
        await until("the typed name is a draft") { model.drafts["t2"] == "Guest" }

        // The field takes the key only after an update of its focus, and nothing shows that update.
        await until("Esc gives the focus to the lanes") {
            window.sendEvent(key(.keyDown, "\u{1b}", code: 53, in: window))
            return window.firstResponder === view.lanes
        }
        // The commit at the focus loss comes in a later update.
        await runLoopPass()
        drawNow(window)
        model.commitDrafts()

        #expect(studio.session.track("t2")?.name == "T2" && !studio.canUndo, "the typed name is saved")
        #expect(model.renamingTrack == nil, "the rename goes on")
        await until("the field shows the saved name") { nameFields(view).last?.stringValue == "T2" }
        await model.close()
    }

    /// C9: in a take, Remove Track is off in the menu and in the header menu. Rename Track stays on and does
    /// nothing, with no beep. Outside a take, Rename Track with no header beeps.
    @Test func aTakeRefusesRenameAndRemove() async throws {
        let hal = CountingHAL()
        let (model, studio, _, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20, device: "duo"))
        studio.environment = hal.environment
        var beeps = 0
        model.beep = { beeps += 1 }
        model.run(.renameTrack)
        #expect(beeps == 1, "outside a take, Rename Track with no header beeps")
        // The header menu selects its row when it appears.
        let menu = headerMenu(model)
        defer { menu.close() }
        #expect(model.isOn(.removeTrack), "outside a take, Remove Track is off in the menu")
        await until("outside a take, Remove Track is on in the header menu") { removeIsOn(menu) == true }

        await model.record()
        try #require(studio.transport == .recording(take: 1))
        for selection in [Selection.none, .range(Marks(tracks: ["t2"]))] {
            model.timeline.selection = selection
            model.run(.renameTrack)
            #expect(beeps == 1, "Rename Track beeps in a take: \(selection)")
            #expect(model.renamingTrack == nil, "Rename Track starts in a take: \(selection)")
        }
        model.startRename("t2")
        #expect(beeps == 1 && model.renamingTrack == nil, "the Rename action acts in a take")
        #expect(model.isOn(.renameTrack), "Rename Track is off, so its item takes Return")
        #expect(!model.isOn(.removeTrack), "Remove Track is on in the menu")
        await until("Remove Track is off in the header menu") { removeIsOn(menu) == false }

        await hal.feed(seconds: 0.2)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(model.isOn(.removeTrack), "after the take, Remove Track is on")
        await model.close()
    }

    /// The items of the header menu of t1 as controls in a window.
    private func headerMenu(_ model: SessionWindow) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: VStack { HeaderMenu(model: model, track: "t1") }.frame(width: 300))
        window.orderFront(nil)
        return window
    }

    /// The state of Remove Track, the first item of `headerMenu`. Nil with no button.
    private func removeIsOn(_ menu: NSWindow) -> Bool? {
        func buttons(_ view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        menu.contentView?.layoutSubtreeIfNeeded()
        // The y of a window goes up, so the first item has the largest y.
        return menu.contentView.flatMap { view in
            buttons(view).max { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }?.isEnabled
        }
    }
}
