import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 8b criterion 12: Auto Level and Auto Level per Track on a real Studio. Tracks t1 to t3 each
/// have a clip of the noise file f1 at 0..<480 000 (10 s). The noise level changes each 0.5 s,
/// so 1 s of a clip and the whole clip give two different gains. A clip of 10 s, not 60 s, keeps
/// each test under 5 s alone.
@Suite(.serialized) @MainActor struct AutoLevelWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws { folder = try TemporaryFolder() }

    func open(device: String = "mic", in parent: URL? = nil) async throws
        -> (SessionWindow, Studio, NSWindow, TimelineScrollView)
    {
        let opened = try await openLanes(
            app,
            try await timelinePackage(in: parent ?? folder.url, tracks: 3, seconds: 10, noise: true, device: device))
        #expect(opened.2.makeFirstResponder(opened.3.lanes))
        return opened
    }

    /// The session after `autoLevel` on whole clips, off the main actor.
    func expected(_ clips: Set<ClipID>, _ mode: LevelMode, _ studio: Studio) async -> Session {
        let (session, url) = (studio.session, studio.url)
        return await Task.detached { autoLevel(clips, mode, of: session, in: url).session }.value
    }

    /// Mutes t3, then levels `marks` with `mode`. Records an issue when the clips of `leveled` do
    /// not get the gains of `autoLevel`, when another clip changes, or when one Undo does not give
    /// back the session before the level.
    func expectLevel(
        _ marks: Marks, _ mode: LevelMode, levels leveled: Set<ClipID>, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let parent = folder.url.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let (model, studio, _, _) = try await open(in: parent)
        model.edit(ripple: false) { session throws(SessionError) in try session.setMuted(true, tracks: ["t3"]) }
        let before = studio.session
        let target = await expected(leveled, mode, studio)
        model.timeline.marks = marks

        await model.level(mode)

        for clip: ClipID in ["c1", "c2", "c3"] {
            let gain = studio.session.clip(clip)?.clip.gain
            let wanted = leveled.contains(clip) ? target.clip(clip)?.clip.gain : .zero
            #expect(
                gain == wanted && (gain != .zero) == leveled.contains(clip),
                "\(label): \(clip) gain \(String(describing: gain)), not \(String(describing: wanted))",
                sourceLocation: sourceLocation)
        }
        model.undo()
        let undone = studio.session == before
        #expect(
            undone && model.alert == nil, "\(label): one Undo does not give back the session",
            sourceLocation: sourceLocation)
        await model.close()
    }

    /// C1, C4: with the empty selection, each command levels every clip, also on the muted t3.
    @Test func noSelectionLevelsEveryClip() async throws {
        try await expectLevel(Marks(), .eachClip, levels: ["c1", "c2", "c3"], "no selection")
        try await expectLevel(Marks(inPoint: 0), .equallyPerTrack, levels: ["c1", "c2", "c3"], "in point only")
    }

    /// C3: a selection with no clip beeps one time and changes nothing. Each value starts after a
    /// level, and the beep also removes the banner of that level (plan gate P2).
    @Test func aSelectionWithNoClipBeeps() async throws {
        let (model, studio, _, _) = try await open()
        var beeps = 0
        model.beep = { beeps += 1 }
        model.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t4", name: "t4", layout: .mono)
        }
        let past = Marks(inPoint: 3_000_000, outPoint: 3_048_000)
        let values: [(Selection, String)] = [
            (.range(Marks(inPoint: 3_000_000, outPoint: 3_048_000, tracks: ["t1"])), "gap on t1"),
            (.range(past), "range with no track past the end"),
            (.range(Marks(tracks: ["t4"])), "track t4 with no clip"),
            (ClipSet(["gone"]).map { .clips($0) } ?? .none, "stale clip set"),
        ]
        for (selection, label) in values {
            model.timeline.marks = Self.oneSecondOnT1
            await model.level(.eachClip)
            await model.level(.eachClip)
            #expect(model.levelReport != nil, "\(label): the second level has no banner before the value")
            let (before, undo, count) = (studio.session, studio.canUndo, beeps)
            model.timeline.selection = selection
            await model.level(.eachClip)
            let same = studio.session == before
            #expect(same && studio.canUndo == undo, "\(label): the session or the undo changed")
            #expect(beeps == count + 1, "\(label): beeps \(beeps - count)")
            #expect(model.timeline.selection == selection, "\(label): the selection changed")
            #expect(model.levelReport == nil, "\(label): the old level banner stays")
        }
        await model.close()
    }

    /// 12d. During a take, Auto Level does nothing and shows no alert, and the take goes on.
    @Test func aTakeRunningChangesNothing() async throws {
        let (model, studio, _, _) = try await open(device: "duo")
        studio.environment = hal.environment
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        await model.level(.eachClip)
        await model.level(.eachClip)
        #expect(model.levelReport != nil, "take running: the second level has no banner before the take")
        await model.record()
        #expect(model.levelReport == nil, "take running: the take start keeps the level banner")
        #expect(studio.transport == .recording(take: 1))
        await hal.feed(seconds: 0.5)
        let (before, undo) = (studio.session, studio.canUndo)
        var beeps = 0
        model.beep = { beeps += 1 }
        #expect(!model.isOn(.autoLevel) && !model.isOn(.autoLevelPerTrack), "take running: the items are on")

        await model.level(.eachClip)

        #expect(studio.session == before && studio.canUndo == undo, "take running: the session changed")
        #expect(model.alert == nil && beeps == 0, "take running: an alert or a beep")
        #expect(studio.transport == .recording(take: 1), "take running: the take ended")
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(model.isOn(.autoLevel), "after the take: the item is off")
        await model.close()
    }

    /// 12g. Option-Command-L gives the two clips of t1 one delta.
    @Test func perTrackGivesOneDelta() async throws {
        let (model, studio, _, _) = try await open()
        model.edit(ripple: false) { session throws(SessionError) in
            let right = try session.split("c1", at: 240_000)
            try session.setGain(Gain(dB: 3)!, clip: right)
        }
        let right = try #require(studio.session.track("t1")?.clips.last?.id)
        let target = await expected(["c1", right], .equallyPerTrack, studio)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 480_000, tracks: ["t1"])

        app.timeline(.autoLevelPerTrack, event: nil, in: nil)

        await until("Option-Command-L levels the clips") { studio.session.clip("c1")?.clip.gain != .zero }
        let left = try #require(studio.session.clip("c1")?.clip.gain.dB)
        let moved = try #require(studio.session.clip(right)?.clip.gain.dB)
        #expect(abs(moved - left - 3) <= 0.001, "per track: \(left) and \(moved)")
        #expect(studio.session == target, "per track: not the gains of autoLevel")
        await model.close()
    }
}
