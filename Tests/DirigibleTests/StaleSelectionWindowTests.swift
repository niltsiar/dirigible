import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A selection whose tracks or clips an undo removed acts as no selection (decision 0017), in a real
/// session window. Tracks t1 to t3 hold one clip each (c1 to c3) of 4 s of noise from 0, at 480 frames
/// per point and 60 pt lanes: x 200 pt is frame 96,000, and y 110 is the lower part of c2 on t2.
@Suite(.serialized) @MainActor struct StaleSelectionWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio, TimelineScrollView) {
        let package = try await timelinePackage(in: folder.url, tracks: 3, seconds: 4, noise: true)
        let (model, studio, _, view) = try await openLanes(app, package)
        await until("the first view is fitted") { view.fitted }
        model.timeline.scale = TimelineScale(framesPerPoint: 480)
        model.timeline.laneHeight = .fixed(60)
        await until("the lanes take the zoom and the height") {
            view.framesPerPoint == 480 && view.lanes.inputs?.laneHeight == 60
        }
        view.scroll(toFrame: 0)
        await studio.perform(.seek(.frame(0)))
        model.beep = {}
        return (model, studio, view)
    }

    /// Adds t5 with the clip c5, selects `selection` there, and undoes the add. The window keeps the
    /// selection.
    func selectRemoved(_ selection: Selection, _ model: SessionWindow, _ studio: Studio) throws {
        let before = studio.session
        model.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t5", name: "T5", layout: .mono)
            try session.place(Clip(id: "c5", file: "f1", start: 0, offset: 0, length: 48_000), on: "t5")
        }
        try #require(studio.session.clip("c5")?.track == "t5")
        model.timeline.selection = selection
        model.undo()
        let undone = studio.session == before
        try #require(undone && model.timeline.selection == selection, "the undo removes t5 and keeps the selection")
    }

    /// C3: Auto Level takes every clip with only removed tracks or only removed clips selected, and its
    /// title says All. With a range, it takes the clips that the range touches on every track.
    @Test func autoLevelTakesTheClipsOfNoSelection() async throws {
        let (model, studio, _) = try await open()
        let range = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t5"])
        let cases: [(String, Selection, L10n, L10n)] = [
            ("tracks", .range(Marks(tracks: ["t5"])), .menuToolsLevelAll, .menuToolsLevelTrackAll),
            ("clips", set("c5"), .menuToolsLevelAll, .menuToolsLevelTrackAll),
            ("tracks and a range", .range(range), .menuToolsLevel, .menuToolsLevelTrack),
        ]
        for (name, selection, title, trackTitle) in cases {
            try selectRemoved(selection, model, studio)
            #expect(app.levelTitle(.autoLevel, for: model) == title, "\(name)")
            #expect(app.levelTitle(.autoLevelPerTrack, for: model) == trackTitle, "\(name) per track")
            await model.level(.eachClip)
            let kept = studio.session.tracks.flatMap(\.clips).filter { $0.gain == .zero }.map(\.id)
            #expect(kept == [], "\(name): clips with no level")
            model.undo()
        }
        await model.close()
    }

    /// C4: I and O select every track by default, as with no selected track.
    @Test func inAndOutSelectEveryTrack() async throws {
        let (model, studio, _) = try await open()
        await studio.perform(.seek(.frame(96_000)))

        try selectRemoved(.range(Marks(tracks: ["t5"])), model, studio)
        model.run(.setIn)
        #expect(
            model.timeline.selection
                == .range(Marks(inPoint: 96_000, tracks: ["t1", "t2", "t3"], tracksByDefault: true)))

        try selectRemoved(.range(Marks(tracks: ["t5"])), model, studio)
        model.run(.setOut)
        #expect(
            model.timeline.selection
                == .range(Marks(outPoint: 96_000, tracks: ["t1", "t2", "t3"], tracksByDefault: true)))
        await model.close()
    }

    /// C4: a click with Command or Shift, and each Shift-drag, start from no selected track. The range
    /// of the selection stays, so a Shift-drag extends it.
    @Test func clicksAndDragsDropTheRemovedTrack() async throws {
        let (model, studio, view) = try await open()
        let track = Selection.range(Marks(tracks: ["t5"]))
        let range = Selection.range(Marks(inPoint: 0, outPoint: 48_000, tracks: ["t5"]))
        func lane(_ x: Double, to end: Double, _ flags: NSEvent.ModifierFlags) throws {
            let (from, to) = (NSPoint(x: x, y: 110), NSPoint(x: end, y: 110))
            view.lanes.mouseDown(with: try mouse(.leftMouseDown, from, in: view, flags: flags))
            if x != end { view.lanes.mouseDragged(with: try mouse(.leftMouseDragged, to, in: view, flags: flags)) }
            view.lanes.mouseUp(with: try mouse(.leftMouseUp, to, in: view, flags: flags))
        }

        try selectRemoved(track, model, studio)
        model.clickHeader("t2", flags: .command)
        #expect(model.timeline.selection == .range(Marks(tracks: ["t2"])), "a Command-click on a header")

        try selectRemoved(track, model, studio)
        try lane(200, to: 200, .command)
        #expect(model.timeline.selection == .range(Marks(tracks: ["t2"])), "a Command-click on a lane")

        try selectRemoved(track, model, studio)
        try lane(200, to: 200, .shift)
        #expect(
            model.timeline.selection == .range(Marks(inPoint: 0, outPoint: 96_000, tracks: ["t2"])),
            "a Shift-click on a lane")

        try selectRemoved(range, model, studio)
        try lane(200, to: 300, [.shift, .command])
        #expect(
            model.timeline.selection == .range(Marks(inPoint: 0, outPoint: 144_000, tracks: ["t2"])),
            "a Shift-Command drag on a lane")

        try selectRemoved(range, model, studio)
        view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, 200, 10, in: view, flags: .shift))
        view.ruler.mouseDragged(with: try rulerMouse(.leftMouseDragged, 300, 10, in: view, flags: .shift))
        view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, 300, 10, in: view, flags: .shift))
        #expect(
            model.timeline.selection
                == .range(
                    Marks(inPoint: 0, outPoint: 144_000, tracks: ["t1", "t2", "t3"], tracksByDefault: true)),
            "a Shift-drag on the ruler")
        await model.close()
    }

    /// Roll Edit to Playhead rolls the join of each track, as with no selected track.
    @Test func rollEditToPlayheadTakesEveryTrack() async throws {
        let (model, studio, _) = try await open()
        model.edit(ripple: false) { session throws(SessionError) in
            try session.splitClips(at: [96_000], on: ["t1", "t2", "t3"])
        }
        await studio.perform(.seek(.frame(100_800)))
        try selectRemoved(.range(Marks(tracks: ["t5"])), model, studio)

        model.run(.rollToPlayhead)

        #expect(studio.session.tracks.map { $0.clips.map(\.start) } == Array(repeating: [0, 100_800], count: 3))
        await model.close()
    }

    /// C3: Split and Show Clips in Finder take every clip with only a removed clip selected.
    @Test func splitAndShowClipsInFinderTakeEveryClip() async throws {
        let (model, studio, _) = try await open()
        var (revealed, beeps): ([[String]], Int) = ([], 0)
        app.reveal = { revealed.append($0.map(\.lastPathComponent)) }
        model.beep = { beeps += 1 }
        await studio.perform(.seek(.frame(96_000)))
        try selectRemoved(set("c5"), model, studio)

        await model.showClipsInFinder()
        model.run(.split)

        #expect(revealed == [["f1.wav"]])
        #expect(studio.session.tracks.map { $0.clips.map(\.start) } == Array(repeating: [0, 96_000], count: 3))
        #expect(beeps == 0)
        await model.close()
    }

    /// Remove Level Over Time with a range takes the ridden clips of every track, as with no selected
    /// track.
    @Test func removeLevelOverTimeTakesTheRangeOnEveryTrack() async throws {
        let (model, studio, _) = try await open()
        model.timeline.selection = set("c1")
        await model.levelOverTime()
        try #require(studio.session.clip("c1")?.clip.ride.isEmpty == false, "c1 has a ride")
        try selectRemoved(.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t5"])), model, studio)

        let target = model.removeRideTarget(in: studio.session)

        #expect(target.clips == ["c1"] && target.range == 48_000..<96_000, "\(target)")
        await model.close()
    }

    /// Reduce Noise and Reduce Bleed with a range take the clips of every track, as Auto Level does.
    @Test func theClipSheetsTakeTheRangeOnEveryTrack() async throws {
        let (model, studio, _) = try await open()
        let selection = Selection.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t5"]))
        try selectRemoved(selection, model, studio)

        #expect(model.denoiseClips(in: studio.session) == ["c1", "c2", "c3"])
        #expect(ReduceBleedDraft.takes(selection, in: studio.session) == ["c1", "c2", "c3"])
        await model.close()
    }

    /// C5: the undo keeps the stored selection, so a redo shows the added track selected again.
    @Test func aRedoShowsTheAddedTrackSelectedAgain() async throws {
        let (model, studio, _) = try await open()
        try selectRemoved(.range(Marks(tracks: ["t5"])), model, studio)
        #expect(model.timeline.selection.headerTracks(in: studio.session) == [])

        model.redo()

        #expect(model.timeline.selection.headerTracks(in: studio.session) == ["t5"])
        await model.close()
    }
}
