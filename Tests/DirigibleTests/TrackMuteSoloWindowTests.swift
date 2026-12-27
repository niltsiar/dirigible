import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Mute and solo C7 and C8 (decision 0039): the M and S buttons of the track headers, and the
/// Track > Mute Track and Solo Track keys. The clicks go to the hit view of the frame view, as
/// `NSWindow.sendEvent` sends them in a key window.
@Suite(.serialized) @MainActor struct TrackMuteSoloWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        try await openLanes(app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20))
    }

    /// The window point of the M or S box of header row `row`.
    func flagPoint(_ flag: TrackFlag, row: Int, in view: TimelineScrollView) throws -> NSPoint {
        try headerBoxPoint(flag == .muted ? 2 : 3, row: row, in: view)
    }

    func flags(_ studio: Studio) -> [String] {
        studio.session.tracks.map { ($0.isMuted ? "M" : "-") + ($0.isSoloed ? "S" : "-") }
    }

    /// C7 a: a click on M of t1, with the lanes as first responder, mutes t1 in one undo entry, and
    /// the session saves. Undo clears it.
    @Test func aClickOnMMutesInOneUndoEntry() async throws {
        let (model, studio, window, view) = try await open()
        #expect(window.makeFirstResponder(view.lanes))
        try #require(!studio.canUndo)

        try clickPoint(try flagPoint(.muted, row: 0, in: view), in: window)

        #expect(flags(studio) == ["M-", "--"], "t1 is muted")
        await until("the session saves") { (try? Session(contentsOf: model.url))?.track("t1")?.isMuted == true }
        model.undo()
        #expect(flags(studio) == ["--", "--"] && !studio.canUndo, "one undo entry")
        await model.close()
    }

    /// The arm button: a click on the box of t2 arms t2, and a click on the on box of t1 disarms
    /// t1. Arm is window state: no mute, no solo, and no undo entry.
    @Test func aClickOnTheArmButtonArms() async throws {
        let (model, studio, window, view) = try await open()
        try #require(model.armed == ["t1"], "t1 arms at open; t2 has the same channel: \(model.armed)")

        try clickPoint(try headerBoxPoint(0, row: 1, in: view), in: window)
        #expect(model.armed == ["t1", "t2"], "a click arms t2: \(model.armed)")
        try clickPoint(try headerBoxPoint(0, row: 0, in: view), in: window)
        #expect(model.armed == ["t2"], "a click on an on button disarms t1: \(model.armed)")

        #expect(flags(studio) == ["--", "--"] && !studio.canUndo, "no mute, no solo, and no undo entry")
        await model.close()
    }

    /// During a take a click on M or S toggles the flag and makes one edit, and a click on R changes
    /// nothing. No click goes to the row, so the track selection stays.
    @Test func aClickDuringATakeTogglesMAndSOnly() async throws {
        let (model, studio, window, view) = try await open()
        // The rows take a transport change at a later run-loop turn: each row reads `canMix`.
        func setTransport(_ transport: Studio.Transport) async {
            let runs = model.headerRuns.rows
            studio.transport = transport
            await until("the rows take the transport") {
                drawNow(window)
                return model.headerRuns.rows > runs
            }
        }
        await setTransport(.recording(take: 1))
        try #require(model.canMix && !model.canEdit, "the take keeps the mix on and the edits off")

        model.timeline.selection = .none
        try clickPoint(try headerBoxPoint(0, row: 1, in: view), in: window)
        try clickPoint(try headerBoxPoint(0, row: 1, in: view), in: window, flags: .shift)
        #expect(model.armed == ["t1"], "R changes nothing during a take: \(model.armed)")
        #expect(flags(studio) == ["--", "--"], "R made no flag: \(flags(studio))")

        try clickPoint(try flagPoint(.muted, row: 1, in: view), in: window)
        #expect(flags(studio) == ["--", "M-"], "M of t2 is on during the take")
        try clickPoint(try flagPoint(.soloed, row: 0, in: view), in: window)
        #expect(flags(studio) == ["-S", "M-"], "S of t1 is on during the take")
        try clickPoint(try flagPoint(.muted, row: 1, in: view), in: window)
        #expect(flags(studio) == ["-S", "--"], "a click on an on M turns it off")
        #expect(model.timeline.selection == .none, "the row did not get the click: \(model.timeline.selection)")
        // Control: a click on the row padding, left of the arm box, selects the track during a take.
        let arm = try headerBoxPoint(0, row: 1, in: view)
        try clickPoint(NSPoint(x: arm.x - 13, y: arm.y), in: window)
        #expect(model.timeline.selection != .none, "control: a click on the row selects")
        await setTransport(.idle)
        try clickPoint(try headerBoxPoint(0, row: 1, in: view), in: window)
        #expect(model.armed == ["t1", "t2"], "control: the same click arms t2 when idle")
        await model.close()
    }

    /// C7 b: a click on S adds a solo; solos add.
    @Test func aClickOnSAddsASolo() async throws {
        let (model, studio, window, view) = try await open()
        try clickPoint(try flagPoint(.soloed, row: 1, in: view), in: window)
        #expect(flags(studio) == ["--", "-S"])
        try clickPoint(try flagPoint(.soloed, row: 0, in: view), in: window)
        #expect(flags(studio) == ["-S", "-S"], "a second solo adds")
        try clickPoint(try flagPoint(.soloed, row: 1, in: view), in: window)
        #expect(flags(studio) == ["-S", "--"], "a click on an on button turns it off")
        await model.close()
    }

    /// C7 c: Option-click sets every track to the new state, one undo entry each. The view gives
    /// `all` from the modifier flags of the click; the on-screen check covers that part.
    @Test func optionClickSetsEveryTrack() async throws {
        let (model, studio, _, _) = try await open()
        model.setFlag(.muted, true, track: "t1", all: true)
        #expect(flags(studio) == ["M-", "M-"], "every track is muted")
        model.setFlag(.muted, false, track: "t1", all: true)
        #expect(flags(studio) == ["--", "--"], "every track is unmuted")
        model.undo()
        #expect(flags(studio) == ["M-", "M-"], "one undo entry for the unmute")
        await model.close()
    }

    /// C7 e: with the name field focused, a click on M still acts.
    @Test func aClickOnMWithTheNameFocusedActs() async throws {
        let (model, studio, window, view) = try await open()
        let editor = try await focusName(in: window)
        editor.insertText("x", replacementRange: NSRange(location: 2, length: 0))
        try #require(model.drafts["t1"] == "T1x", "the typed name is a draft")

        try clickPoint(try flagPoint(.muted, row: 0, in: view), in: window)

        #expect(flags(studio) == ["M-", "--"], "the click acts with the name focused")
        #expect(
            window.firstResponder === editor && model.drafts["t1"] == "T1x",
            "U22: the field keeps the focus and the draft")
        await model.close()
    }

    /// C8 a: with the lanes as first responder and a range on t1 and t2, Shift-M mutes both when one
    /// is unmuted, and unmutes both when both are muted.
    @Test func shiftMMutesTheSelectedTracks() async throws {
        let (model, studio, window, view) = try await open()
        #expect(window.makeFirstResponder(view.lanes))
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1", "t2"])
        model.setFlag(.muted, true, track: "t2", all: false)
        let shiftM = key(.keyDown, "M", code: 46, in: window)

        app.timeline(.muteTracks, event: shiftM, in: window)
        #expect(flags(studio) == ["M-", "M-"], "one unmuted track: both mute")
        app.timeline(.muteTracks, event: shiftM, in: window)
        #expect(flags(studio) == ["--", "--"], "both muted: both unmute")
        app.timeline(.soloTracks, event: key(.keyDown, "S", code: 1, in: window), in: window)
        #expect(flags(studio) == ["-S", "-S"], "Shift-S solos both")
        await model.close()
    }
}
