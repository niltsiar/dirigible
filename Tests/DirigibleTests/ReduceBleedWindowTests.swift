import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Reduce Bleed... and the item of the clip menu in the session window (decision 0087 D8,
/// criterion C15). The tracks t1 (a device, no role), t2 (a device, dialogue), t3 (a device, music),
/// and t4 (an app track) each hold the clip c<n> of 3 s of the silent file `f1`.
@Suite(.serialized) @MainActor struct ReduceBleedWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    @concurrent nonisolated static func package(in folder: URL) async throws -> URL {
        let url = try await timelinePackage(in: folder, tracks: 4, seconds: 3, audio: true)
        var session = try Session(contentsOf: url)
        try session.setRole(.dialogue, tracks: ["t2"])
        try session.setRole(.music, tracks: ["t3"])
        try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t4")
        try session.write(to: url)
        return url
    }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        try await openLanes(app, try await Self.package(in: folder.url))
    }

    func set(_ ids: ClipID...) -> Selection { ClipSet(Set(ids)).map { .clips($0) } ?? .none }

    /// C15: the item is on for a clip on a device track, and off for no clip, a clip on a music track,
    /// and a clip on an app track (an app track records no room). A selection with a clip that it takes
    /// and one that it does not take is on. Repair Sound is on for each clip, as the control.
    @Test func menuStateForEachSelection() async throws {
        let (model, _, _, _) = try await open()
        let cases: [(String, Selection, bleed: Bool, repair: Bool)] = [
            ("no selection", .none, false, false), ("a clip with no role", set("c1"), true, true),
            ("a dialogue clip", set("c2"), true, true), ("a music clip", set("c3"), false, true),
            ("a clip on an app track", set("c4"), false, true),
            ("a mic clip and a music clip", set("c1", "c3"), true, true),
            (
                "a range past the clips", .range(Marks(inPoint: 2_000_000, outPoint: 2_000_010, tracks: ["t1"])), false,
                false
            ),
            ("the track of a mic", .range(Marks(tracks: ["t1"])), true, true),
            ("the music track", .range(Marks(tracks: ["t3"])), false, true),
            ("the app track", .range(Marks(tracks: ["t4"])), false, true),
        ]
        for (name, selection, bleed, repair) in cases {
            model.timeline.selection = selection
            #expect(model.isOn(.reduceBleed) == bleed, "\(name)")
            #expect(model.isOn(.repairSound) == repair, "\(name): Repair Sound")
        }
        await model.close()
    }

    /// C15: the item is off during a take, a take that finalizes, an import, a paste, a split, a clip
    /// render, a drift fix, a sync, a level, a job of the window, and while a sheet shows; it is on
    /// again at the end. Each state gives the state of Repair Sound.
    @Test func menuStateForEachStartState() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = set("c1")
        func run(_ kind: ImportRun.Kind) -> Studio.Transport {
            .importing(ImportRun(name: "x", kind: kind, flags: ImportFlags()))
        }
        let busy: [(String, Studio.Transport)] = [
            ("a take", .recording(take: 1)), ("a take that finalizes", .finalizing(take: 1)),
            ("an import", run(.file)), ("a paste", run(.paste)), ("a split", run(.split)),
            ("a clip render", run(.clipRender)), ("a drift fix", run(.drift)), ("a sync", .syncing),
            ("a level", .leveling),
        ]
        for (name, transport) in busy {
            studio.transport = transport
            #expect(!model.isOn(.reduceBleed) && !model.isOn(.repairSound), "\(name)")
        }
        studio.transport = .idle
        #expect(model.isOn(.reduceBleed) && model.isOn(.repairSound), "after the jobs")

        model.importJob = ImportJob()
        #expect(!model.isOn(.reduceBleed) && !model.isOn(.repairSound), "a job of the window")
        model.importJob = nil

        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        #expect(model.isOn(.reduceBleed) == model.isOn(.repairSound), "playback")
        #expect(model.isOn(.reduceBleed), "Repair Sound is on during playback, so Reduce Bleed is too")
        studio.play.playback = .stopped

        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRecording(Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 1, armedTracks: ["t1"]))
        }
        #expect(!model.isOn(.reduceBleed) && !model.isOn(.repairSound), "a take that waits for finalize")
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setRecording(nil) }

        model.run(.reduceNoise)
        #expect(model.denoiseDraft != nil && !model.isOn(.reduceBleed), "the Reduce Noise sheet shows")
        model.denoiseDraft = nil
        model.run(.reduceBleed)
        #expect(model.debleedDraft != nil && !model.isOn(.reduceBleed) && !model.isOn(.repairSound), "its own sheet")
        await model.close()
    }

    /// C15: the item opens the sheet on the clips that it takes, and a selection with none beeps and
    /// opens no sheet. Fail: a sheet on a music clip or an app clip.
    @Test func theItemOpensTheSheetOnTheTakenClips() async throws {
        let (model, _, _, _) = try await open()
        var beeps = 0
        model.beep = { beeps += 1 }
        for (name, selection) in [("no clip", Selection.none), ("a music clip", set("c3")), ("an app clip", set("c4"))]
        {
            model.timeline.selection = selection
            model.run(.reduceBleed)
            #expect(model.debleedDraft == nil, "\(name)")
        }
        #expect(beeps == 3)
        model.timeline.selection = set("c1", "c3", "c4")
        model.run(.reduceBleed)
        #expect(model.debleedDraft?.clips == ["c1"], "\(String(describing: model.debleedDraft))")
        #expect(model.debleedDraft?.reference == "t4", "the one app track is the reference")
        await model.close()
    }

    /// C15 (plan gate 1 item 24): an archived session gives the item the state of Repair Sound, and the
    /// command unarchives first and then opens the sheet.
    @Test func anArchivedSessionUnarchivesFirst() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = set("c1")
        _ = try await studio.archive { _ in }
        #expect(studio.isArchived && TimelineCommand.reduceBleed.unarchivesFirst)
        #expect(model.isOn(.reduceBleed) == model.isOn(.repairSound))

        model.run(.reduceBleed)

        await until("the sheet opens after the unarchive") { model.debleedDraft != nil }
        #expect(!studio.isArchived)
        await model.close()
    }

    /// C15: a right-click on a clip shows Reduce Bleed after Repair Sound, on for a mic clip and off for
    /// a music clip and an app clip. Control: Repair Sound is on in each of them.
    @Test func theLaneMenuShowsTheItemInItsState() async throws {
        let (model, studio) = try await timelineModel(try await Self.package(in: folder.url), app: app)
        let (window, view) = standaloneLanes(model, studio)
        func item(y: Double, _ title: L10n) throws -> NSMenuItem? {
            let menu = try #require(view.lanes.menu(for: try mouse(.rightMouseDown, NSPoint(x: 120, y: y), in: view)))
            let titles = menu.items.map(\.title)
            let repair = try #require(titles.firstIndex(of: L10n.menuToolsRepairSound.text), "\(titles)")
            #expect(titles[repair + 1] == L10n.menuToolsReduceBleed.text, "\(titles)")
            return menu.items.first { $0.title == title.text }
        }
        for (name, y, on) in [
            ("a mic clip", 10.0, true), ("a music clip", 210.0, false), ("an app clip", 310.0, false),
        ] {
            #expect(try item(y: y, .menuToolsReduceBleed)?.isEnabled == on, "\(name)")
            #expect(try item(y: y, .menuToolsRepairSound)?.isEnabled == true, "\(name): Repair Sound")
        }
        window.close()
        await model.close()
    }

    /// C15: the title of the item ends with the ellipsis in each language, as the Reduce Noise title,
    /// because the item opens a sheet.
    @Test func theTitleEndsWithAnEllipsisInEachLanguage() throws {
        for language in AppLanguage.allCases.map(\.rawValue) {
            let title = try #require(try stringsTable(language)[L10n.menuToolsReduceBleed.rawValue], "\(language)")
            #expect(title.hasSuffix("\u{2026}") && !title.contains("..."), "\(language): \(title)")
        }
    }
}
