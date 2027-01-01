import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The context menu of the lanes (decision 0037, criteria C16 and C20, `ui-panel.md` 4 and 5). The
/// lanes of `standaloneLanes` (512 frames per point, 100 pt lanes): c1 is x 0 to 1875 pt on t1
/// and c2 is on t2, each split at 48 000 and 96 000 (x 93.75 and 187.5 pt).
@Suite(.serialized) @MainActor struct LaneMenuTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func lanes() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let url = try await timelinePackage(in: folder.url, tracks: 2, seconds: 20)
        var session = try Session(contentsOf: url)
        _ = try session.splitClips(at: [48_000, 96_000], on: session.tracks.map(\.id))
        try session.write(to: url)
        let (model, studio) = try await timelineModel(url, app: app)
        let (window, view) = standaloneLanes(model, studio)
        return (model, studio, window, view)
    }

    func menu(_ view: TimelineScrollView, _ x: Double, _ y: Double) throws -> NSMenu {
        try #require(view.lanes.menu(for: try mouse(.rightMouseDown, NSPoint(x: x, y: y), in: view)))
    }

    /// `LaneMenu.groups` of a range with a clipboard, where Split and each edit can run.
    func groups(
        selection: Bool = true, clips: Bool = false, stereo: Bool = false, denoise: Bool = false, restore: Bool = false,
        clipboard: Bool = true, split: Bool = true, canEdit: Bool = true, canRipple: Bool = true,
        reference: Bool = false, sync: Bool = false
    ) -> [[LaneMenu.Item]] {
        LaneMenu.groups(
            selection: selection, clips: clips, stereo: stereo, denoise: denoise, restore: restore,
            clipboard: clipboard, split: split, canEdit: canEdit, canRipple: canRipple, closeGaps: false,
            reference: reference, sync: sync)
    }

    /// U8: a right-click on a clip outside the selection selects that clip, as a click does.
    /// Control: a menu on the old Marks.
    @Test func aRightClickOnAnUnselectedClipSelectsIt() async throws {
        let (model, _, _, view) = try await lanes()
        model.timeline.marks = Marks(inPoint: 0, outPoint: 1_000, tracks: ["t2"])
        _ = try menu(view, 120, 10)
        #expect(model.timeline.selection == .clips(ClipSet("c1@48000")))
        await model.close()
    }

    /// Run split-no-cut criterion C5: a right-click on c1@48000 selects it as a clip set, and Split shows
    /// when the playhead is inside the clip. Control: with the playhead after the clip, Split hides.
    @Test func aRightClickOnAClipShowsSplitWithThePlayheadInIt() async throws {
        let (model, studio, _, view) = try await lanes()
        func commands(_ menu: NSMenu) -> [TimelineCommand] {
            menu.items.compactMap { $0.representedObject as? TimelineCommand }
        }

        await studio.perform(.seek(.frame(60_000)))
        #expect(commands(try menu(view, 120, 10)).contains(.split))
        model.timeline.selection = .none
        await studio.perform(.seek(.frame(200_000)))
        #expect(!commands(try menu(view, 120, 10)).contains(.split))
        await model.close()
    }

    /// U8: inside the selection and in a gap, the Marks stay. Control: a right-click that selects
    /// the clip under it.
    @Test func aRightClickInTheSelectionKeepsIt() async throws {
        let (model, _, _, view) = try await lanes()
        let marks = Marks(inPoint: 20_000, outPoint: 120_000, tracks: ["t1", "t2"])
        model.timeline.marks = marks
        _ = try menu(view, 120, 10)
        #expect(model.timeline.marks == marks, "inside the selection")
        _ = try menu(view, 2_000, 10)
        #expect(model.timeline.marks == marks, "in a gap after the clips")
        await model.close()
    }

    /// U8: a Control-click starts no press: no gesture, and the Marks stay. Control: a press.
    @Test func aControlClickStartsNoPress() async throws {
        let (model, _, _, view) = try await lanes()
        let marks = Marks(inPoint: 0, outPoint: 1_000, tracks: ["t2"])
        model.timeline.marks = marks
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 120, y: 10), in: view, flags: .control))
        #expect(!view.gesture.isActive)
        view.lanes.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 120, y: 10), in: view, flags: .control))
        #expect(model.timeline.marks == marks)
        await model.close()
    }

    /// A pending take leaves the item on: only a take that runs hides it.
    @Test func theLaneMenuRecordsOverTheSelection() {
        let item = [LaneMenu.Item(command: .recordSelection, enabled: true)]
        func has(_ groups: [[LaneMenu.Item]]) -> Bool { groups.joined().contains { $0.command == .recordSelection } }
        #expect(groups().contains(item), "a range")
        #expect(groups(clips: true, canRipple: false).contains(item), "clips under a pending take")
        #expect(!has(groups(selection: false)), "no selection")
        #expect(!has(groups(canEdit: false)), "a take")
    }

    /// Each item runs the command of its Edit or Markers item. Control: an item with no action.
    @Test func eachItemRunsItsCommand() async throws {
        let (model, studio, _, view) = try await lanes()
        // Record over Selection finds no device "mic" here, so it starts no take.
        studio.environment = CountingHAL().environment
        model.timeline.marks = Marks(inPoint: 40_000, outPoint: 100_000, tracks: ["t1"])
        model.run(.copy)
        let menu = try menu(view, 120, 10)
        model.leafCalls = []
        for item in menu.items {
            if let action = item.action, let target = item.target { NSApp.sendAction(action, to: target, from: item) }
        }
        #expect(
            model.leafCalls == [
                "cut", "copy", "paste", "fill", "insert", "replace", "duplicate", "delete", "deleteCloseGap", "split",
                "reduceNoise", "repairSound", "reduceBleed", "levelOverTime", "fade", "recordSelection",
                "addMarker", "addChapter",
            ])
        await model.close()
    }
}
