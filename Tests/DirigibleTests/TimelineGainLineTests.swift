import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleTimeline

/// Criteria L4 to L7 of run 11b-1 in a real session window, as `TimelineMouseTests` sends the
/// events. c1 is trimmed to 102,400 ..< 153,600: x 200 to 300 pt on lane 0 at 512 frames per point
/// and 100 pt lanes. At 0 dB its gain band is y 0 to 6, and its fade-in handle is x 200 to 208,
/// y 0 to 8.
@Suite(.serialized) @MainActor struct TimelineGainLineTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func lanes(_ edit: (inout Session) throws(SessionError) -> Void = { _ throws(SessionError) in })
        async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView)
    {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.trim("c1", to: 102_400..<153_600)
            try edit(&s)
        }
        let (window, view) = standaloneLanes(model, studio)
        return (model, studio, window, view)
    }

    func send(_ type: NSEvent.EventType, _ view: TimelineScrollView, _ x: Double, _ y: Double, clicks: Int = 1)
        throws
    {
        try laneMouse(type, x, y, in: view, clicks: clicks)
    }

    /// The text of `readout` in the language of the app (the tables: `GainLineRendererTests`).
    func text(_ readout: GestureReadout) -> String {
        ReadoutLayer.text(readout, rate: 48_000, locale: .current) { $0.text }
    }

    func readout(_ view: TimelineScrollView) -> String? {
        view.lanes.readout.isHidden ? nil : view.lanes.readout.string as? String
    }

    @Test func aGainDragIsOneUndoEntry() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session

        try send(.leftMouseDown, view, 250, 3)
        try send(.leftMouseDragged, view, 250, 13)
        #expect(view.lanes.inputs?.session.clip("c1")?.clip.gain == Gain(dB: -6), "the preview")
        #expect(studio.session == before)
        try send(.leftMouseUp, view, 250, 13)

        #expect(studio.session.clip("c1")?.clip.gain == Gain(dB: -6))
        #expect(model.timeline.selection == .clips(ClipSet("c1")))
        model.undo()
        #expect(studio.session == before, "one undo entry")
        window.close()
        await model.close()
    }

    @Test func aFadeHandleDragIsOneUndoEntry() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session

        try send(.leftMouseDown, view, 204, 4)
        try send(.leftMouseDragged, view, 250, 4)
        try send(.leftMouseUp, view, 250, 4)

        #expect(studio.session.clip("c1")?.clip.fades == Fades(fadeIn: 23_552, fadeOut: 0))
        model.undo()
        #expect(studio.session == before, "one undo entry")
        window.close()
        await model.close()
    }

    @Test func escapeCancelsAGainDrag() async throws {
        let (model, studio, window, view) = try await lanes()
        let before = studio.session

        try send(.leftMouseDown, view, 250, 3)
        try send(.leftMouseDragged, view, 250, 13)
        #expect(view.lanes.inputs?.session != before, "the drag shows a preview")
        #expect(view.cancelGesture())
        #expect(view.lanes.inputs?.session == before)
        try send(.leftMouseUp, view, 250, 13)
        #expect(studio.session == before)
        window.close()
        await model.close()
    }

    /// c1 at -6 dB: its line is at y 10, and its band is y 7 to 13.
    @Test func aDoubleClickResetsTheGain() async throws {
        let (model, studio, window, view) = try await lanes { s throws(SessionError) in
            try s.setGain(Gain(dB: -6)!, clip: "c1")
        }
        let before = studio.session

        try send(.leftMouseDown, view, 250, 10, clicks: 2)
        try send(.leftMouseUp, view, 250, 10, clicks: 2)
        #expect(studio.session.clip("c1")?.clip.gain == .zero)
        try send(.leftMouseDown, view, 250, 3, clicks: 2)
        try send(.leftMouseUp, view, 250, 3, clicks: 2)

        model.undo()
        #expect(studio.session == before, "one undo entry, the second double-click made none")
        window.close()
        await model.close()
    }
}
