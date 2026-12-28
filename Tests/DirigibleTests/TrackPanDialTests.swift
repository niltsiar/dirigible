import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C11 of run track-pan: the pan dial of a header row, with no SwiftUI host. The drag tracks the
/// mouse in a loop that reads the event queue, so the tests call `beginDrag`, `dragBy`, and
/// `endDrag`, as `mouseDown` does. The on-screen check covers the real drag.
@Suite(.serialized) @MainActor struct TrackPanDialTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func pan(_ position: Int) -> TrackPan { try! TrackPan(position) }

    /// A 2-track model with 20 s of audio, so a play runs during a test. Each `case` gets its own
    /// package.
    func model(case name: String = "") async throws -> (SessionWindow, Studio) {
        let url = folder.url.appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try await timelineModel(
            try await timelinePackage(in: url, tracks: 2, seconds: 20, audio: true), app: app)
    }

    /// The dial of `track` with the session pan, in a window, so an event has a target.
    func dial(_ model: SessionWindow, _ studio: Studio, enabled: Bool = true) -> (NSWindow, PanDial) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = PanDial()
        window.contentView?.addSubview(view)
        view.update(
            model: model, track: "t1", name: "T1", stereo: false, pan: studio.session.track("t1")?.pan ?? .center,
            enabled: enabled)
        return (window, view)
    }

    func setPan(_ studio: Studio, _ position: Int) throws {
        try studio.changeMix(.pans(["t1": pan(position)]))
    }

    func click(_ view: PanDial, _ window: NSWindow, count: Int, flags: NSEvent.ModifierFlags = []) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: count, pressure: 1))
        view.mouseDown(with: event)
    }

    func play(_ studio: Studio) async {
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        await until("the play feed runs") { studio.play.playback != .stopped }
    }

    /// Up or right moves toward R, 1 step for each point, and with Shift 1 step for each 4 points.
    /// The drag plays its value with no edit; the mouse-up is one edit.
    @Test func aDragPreviewsWithNoEditAndItsReleaseIsOneEdit() async throws {
        let (model, studio) = try await model()
        let (window, view) = dial(model, studio)
        let revision = studio.sessionRevision

        view.beginDrag()
        view.dragBy(10, fine: false)
        view.dragBy(-4, fine: false)
        view.dragBy(8, fine: true)
        #expect(
            studio.play.preview?.change == .pan(pan(8)),
            "C11: the drag plays its value: \(String(describing: studio.play.preview))")
        #expect(view.doubleValue == 8, "C11: the knob shows the drag value")
        #expect(studio.sessionRevision == revision, "C11: no edit during the drag")
        view.dragBy(500, fine: false)
        view.dragBy(-1, fine: false)
        #expect(
            studio.play.preview?.change == .pan(pan(99)), "C11: the travel stops at R 100, so a turn back acts at once")
        view.endDrag()

        #expect(studio.session.track("t1")?.pan == pan(99), "C11: the mouse-up sets the pan")
        #expect(studio.sessionRevision == revision + 1, "C11: one edit")
        #expect(studio.play.preview == nil, "C11: the preview ends")
        try studio.undo()
        #expect(studio.session.track("t1")?.pan == .center, "C11: one undo step")
        window.close()
        await model.close()
    }

    /// A double-click after a drag of its first click, and an Option-click, set C in one undo step:
    /// stopped, playing, and in a live take.
    @Test func aDoubleClickAndAnOptionClickSetCenterInOneUndoStep() async throws {
        for state in ["stopped", "playing", "take"] {
            for gesture in ["double-click", "Option-click"] {
                let (model, studio) = try await model(case: "\(state)-\(gesture)")
                try setPan(studio, -30)
                if state == "playing" { await play(studio) }
                if state == "take" { studio.transport = .recording(take: 1) }
                let (window, view) = dial(model, studio)
                let entries = studio.history.entries.count

                if gesture == "double-click" {
                    view.beginDrag()
                    view.dragBy(5, fine: false)
                    view.endDrag()
                    try click(view, window, count: 2)
                } else {
                    try click(view, window, count: 1, flags: .option)
                }

                let name = "\(gesture), \(state)"
                #expect(studio.session.track("t1")?.pan == .center, "C11: \(name) sets C")
                #expect(studio.history.entries.count == entries + 1, "C11: \(name) is one undo step")
                if state == "take" { studio.transport = .idle }
                if state == "playing" { await studio.perform(.playStop) }
                try studio.undo()
                #expect(studio.session.track("t1")?.pan == pan(-30), "C11: one undo gives back L 30 after \(name)")
                window.close()
                await model.close()
            }
        }
    }

    /// An arrow key is one edit of 1 step, and Shift-arrow of 10 steps. VoiceOver increments by 1.
    @Test func theArrowAndShiftArrowStepThePan() async throws {
        let (model, studio) = try await model()
        let (window, view) = dial(model, studio)
        func arrow(_ scalar: Int, code: UInt16, shift: Bool = false) throws -> NSEvent {
            let characters = String(Character(UnicodeScalar(UInt32(scalar))!))
            return try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: shift ? [.shift, .function, .numericPad] : [.function, .numericPad],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        let start = studio.sessionRevision

        view.keyDown(with: try arrow(NSRightArrowFunctionKey, code: 124))
        #expect(studio.session.track("t1")?.pan == pan(1), "C11: right is 1 step toward R")
        view.keyDown(with: try arrow(NSLeftArrowFunctionKey, code: 123, shift: true))
        #expect(studio.session.track("t1")?.pan == pan(-9), "C11: Shift-left is 10 steps toward L")
        view.keyDown(with: try arrow(NSUpArrowFunctionKey, code: 126, shift: true))
        #expect(studio.session.track("t1")?.pan == pan(1), "C11: Shift-up is 10 steps toward R")
        #expect(view.accessibilityPerformDecrement(), "C11: VoiceOver decrements")
        #expect(studio.session.track("t1")?.pan == .center, "C11: a VoiceOver decrement is 1 step")
        #expect(studio.sessionRevision == start + 4, "C11: one edit for each step")
        try setPan(studio, 95)
        view.keyDown(with: try arrow(NSUpArrowFunctionKey, code: 126, shift: true))
        #expect(studio.session.track("t1")?.pan == pan(100), "C11: a step stops at R 100")
        window.close()
        await model.close()
    }

    /// A VoiceOver value that is not finite or not in `Int` range changes nothing and does not trap;
    /// a fraction rounds to the nearest position.
    @Test func aVoiceOverValueOutsideIntKeepsThePan() async throws {
        let (model, studio) = try await model()
        try setPan(studio, -20)
        let (window, view) = dial(model, studio)
        let revision = studio.sessionRevision

        for refused in [Double.nan, .infinity, -.infinity, 1e300] {
            view.setAccessibilityValue(NSNumber(value: refused))
            #expect(studio.session.track("t1")?.pan == pan(-20), "\(refused) keeps the pan")
        }
        #expect(studio.sessionRevision == revision, "no edit")
        view.setAccessibilityValue(NSNumber(value: 30.4))
        #expect(studio.session.track("t1")?.pan == pan(30), "30.4 sets R 30")
        window.close()
        await model.close()
    }

    /// The header menu has Center Pan only when a track of the menu is off C, and it sets C on each
    /// in one undo step.
    @Test func centerPanShowsOnlyOffCenterAndIsOneUndoStep() async throws {
        let (model, studio) = try await model()
        #expect(model.centerPanTracks("t1").isEmpty, "C11: no item at C")
        try studio.changeMix(.pans(["t1": pan(-30), "t2": pan(40)]))
        #expect(model.centerPanTracks("t1") == ["t1"], "C11: the item of an unselected row acts on its track")
        model.timeline.selection = .range(Marks(tracks: ["t1", "t2"]))
        #expect(model.centerPanTracks("t2") == ["t1", "t2"], "C11: the item of a selected row acts on the selection")
        let entries = studio.history.entries.count

        model.setPan(.center, tracks: model.centerPanTracks("t2"))

        #expect(studio.session.tracks.allSatisfy { $0.pan == .center }, "C11: Center Pan sets C")
        #expect(studio.history.entries.count == entries + 1, "C11: one undo step")
        #expect(model.centerPanTracks("t1").isEmpty, "C11: no item after the reset")
        await model.close()
    }
}
