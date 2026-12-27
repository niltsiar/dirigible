import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Shift-Command roll and slip drags in a real session window (decision 0020, criteria C20 and
/// C22). The lanes are 512 frames per point and 100 pt lanes (`standaloneLanes`): c1 of t1 is split
/// at x 900 into a left and a right clip, and c1 of t2 is whole.
@Suite(.serialized) @MainActor struct RollSlipMouseTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    static let flags: NSEvent.ModifierFlags = [.shift, .command]

    init() throws { folder = try TemporaryFolder() }

    /// The window with the split session, the id of the left clip, and the session before the roll.
    func joined() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView, ClipID) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        try studio.edit(ripple: false) { s throws(SessionError) in _ = try s.splitClips(at: [460_800], on: ["t1"]) }
        let (window, view) = standaloneLanes(model, studio)
        return (model, studio, window, view, try #require(studio.session.tracks[0].clips.first).id)
    }

    func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, _ view: TimelineScrollView) throws {
        try laneMouse(type, x, y, in: view, flags: type == .leftMouseDown ? Self.flags : [])
    }

    /// C22: a slip drag is one undo entry, and the box stays.
    @Test func aSlipDragIsOneUndoEntry() async throws {
        let (model, studio, window, view, left) = try await joined()
        let before = studio.session
        let clip = try #require(before.clip(left)?.clip)
        // The left clip is at offset 0: its content slips to the left only (a drag to the left).
        try send(.leftMouseDown, 500, 30, view)
        try send(.leftMouseDragged, 450, 30, view)
        drawNow(window)
        try send(.leftMouseUp, 450, 30, view)
        #expect(studio.session.clip(left)?.clip.offset == clip.offset + 25_600)
        #expect(studio.session.clip(left)?.clip.range == clip.range, "the box stays")
        model.undo()
        #expect(studio.session == before)
        window.close()
        await model.close()
    }
}
