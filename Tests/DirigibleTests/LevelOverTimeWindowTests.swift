import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Level Over Time and Remove Level Over Time in the session window. The tracks t1 (no role), t2 (dialogue), t3 (music), and t4
/// (effects) each hold the clip c<n> of 3 s of the file `f1`, which has four levels
/// (`ReduceNoiseWindowTests.rolesPackage`).
@Suite(.serialized) @MainActor struct LevelOverTimeWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio, NSWindow) {
        let package = try await ReduceNoiseWindowTests.rolesPackage(in: folder.url)
        let (model, studio, window, _) = try await openLanes(app, package)
        return (model, studio, window)
    }

    func ride(_ clip: ClipID, _ studio: Studio) -> GainEnvelope { studio.session.clip(clip)?.clip.ride ?? .empty }

    func levelOverTime(_ model: SessionWindow, _ selection: Selection) async {
        model.timeline.selection = selection
        await model.levelOverTime()
    }

    /// The item is on with an idle studio, no dialog, and a selection that holds a clip of any
    /// track role. Controls: an empty selection, a range past the clips, a take, an import run, and
    /// a sheet turn it off. A selection of music clips only is on (fail: the noise role filter).
    @Test func menuStateForEachStartState() async throws {
        let (model, studio, _) = try await open()
        let cases: [(String, Selection, Bool)] = [
            ("no selection", .none, false), ("a click on a clip with no role", set("c1"), true),
            ("a dialogue clip", set("c2"), true), ("a music clip only", set("c3"), true),
            ("music and effects clips", set("c3", "c4"), true),
            ("a range on a track with a clip", .range(Marks(inPoint: 0, outPoint: 1000, tracks: ["t1"])), true),
            ("a range past the clips", .range(Marks(inPoint: 2_000_000, outPoint: 2_000_010, tracks: ["t1"])), false),
            ("a track", .range(Marks(tracks: ["t2"])), true),
        ]
        for (name, selection, on) in cases {
            model.timeline.selection = selection
            #expect(model.isOn(.levelOverTime) == on, "\(name)")
        }

        model.timeline.selection = set("c1")
        studio.transport = .recording(take: 1)
        #expect(!model.isOn(.levelOverTime), "a take")
        studio.transport = .importing(ImportRun(name: "x", kind: .file, flags: ImportFlags()))
        #expect(!model.isOn(.levelOverTime), "an import run")
        studio.transport = .idle
        #expect(model.isOn(.levelOverTime), "after the run")
        model.denoiseDraft = DenoiseDraft(clips: ["c1"], in: studio.session, defaults: nil, region: nil)
        #expect(!model.isOn(.levelOverTime), "a sheet shows")
        await model.close()
    }

    /// One Level Over Time on two clips is one undo step; a second run with no change gives the same
    /// rides and no undo entry.
    @Test func undoRedoAndSecondRun() async throws {
        let (model, studio, _) = try await open()
        let before = studio.session

        await levelOverTime(model, set("c1", "c2"))

        let first = studio.session
        #expect(model.alert == nil && !ride("c1", studio).isEmpty && !ride("c2", studio).isEmpty)
        try studio.undo()
        #expect(studio.session == before && !studio.canUndo, "one undo step")
        try studio.redo()
        #expect(studio.session == first, "redo")

        await levelOverTime(model, set("c1", "c2"))

        #expect(studio.session == first && model.alert == nil, "the second run gives the same rides")
        try studio.undo()
        #expect(studio.session == before, "the second run made no undo entry")
        await model.close()
    }

    /// C9 (g), near input: one silent clip and two speech clips give a warning banner with the
    /// sentence for one unmeasured clip, and VoiceOver hears "Leveled 2 clips". A silent clip alone
    /// gives the banner, no "Leveled" sentence, and no undo entry.
    @Test func resultBannerFromARun() async throws {
        let package = try await AutoLevelWindowTests.quietPackage(in: folder.url, tracks: 2, clip: "s", peak: 0)
        let (model, studio, _, _) = try await openLanes(app, package)
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }

        await levelOverTime(model, set("c1", "c2", "s"))

        let result = try #require(model.rideReport?.result)
        #expect(result.leveled == 2 && result.unmeasured == 1, "\(result)")
        #expect(ride("s", studio).isEmpty, "the silent clip has no ride")
        await until("the banner shows") { model.shown.banners.contains { $0.key == "rideReport.1" } }
        let banner = try #require(model.shown.banners.first { $0.key == "rideReport.1" })
        #expect(banner.kind == .warning && banner.text == L10n.rideUnmeasuredOne.text, "\(banner.text)")
        #expect(heard.contains(L10n.rideDone(RideResult(leveled: 2, unmeasured: 1, gain: result.gain))), "\(heard)")

        let session = studio.session
        await levelOverTime(model, set("s"))

        #expect(studio.session == session && model.alert == nil, "a silent clip alone writes nothing")
        #expect(model.rideReport?.result == RideResult(leveled: 0, unmeasured: 1, gain: 0))
        await until("the second banner shows") { model.shown.banners.contains { $0.key == "rideReport.2" } }
        let second = try #require(model.shown.banners.first { $0.key == "rideReport.2" })
        #expect(second.text == L10n.rideUnmeasuredOne.text, "\(second.text)")
        await model.close()
    }

    /// The banner Cancel changes no clip, adds no undo step, shows no alert, and VoiceOver
    /// reads the Level Over Time cancel text once.
    @Test func cancelNamesTheCommand() async throws {
        let (model, studio, _) = try await open()
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        let hold = Gate.afterFirstBlock()
        defer { hold.open() }
        studio.environment.loudnessBlock = { hold.waitOnce() }
        let before = studio.session
        model.timeline.selection = set("c1")

        let run = Task { await model.levelOverTime() }
        await until("the ride holds") { hold.isHeld }
        #expect(studio.transport == .riding)
        model.cancelReadJob()
        hold.open()
        await run.value

        #expect(studio.session == before && !studio.canUndo && model.alert == nil)
        #expect(heard == [L10n.rideCanceled.text], "\(heard)")
        #expect(model.rideReport == nil)
        await model.close()
    }
}
