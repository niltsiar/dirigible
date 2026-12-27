import AppKit
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Repair Sound in the session window (decision 0064, criterion C13). The tracks t1 (no
/// role), t2 (dialogue), t3 (music), and t4 (effects) each hold the clip c<n> of 3 s of the noise
/// file `f1` (`ReduceNoiseWindowTests.rolesPackage`).
@Suite(.serialized) @MainActor struct RepairSoundWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio) {
        let (model, studio, _, _) = try await openLanes(
            app, try await ReduceNoiseWindowTests.rolesPackage(in: folder.url))
        return (model, studio)
    }

    /// C13 and C9 (f): Repair renders each selected clip, also on a music track, onto a new file in one
    /// undo entry. The lanes show the new files, so no banner opens, and VoiceOver hears the count once.
    /// Control: the draft with no box on renders nothing.
    @Test func repairSoundShowsNoBannerAndIsAnnounced() async throws {
        let (model, studio) = try await open()
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        let before = studio.session
        model.timeline.selection = set("c1", "c3")
        model.run(.repairSound)
        var draft = try #require(model.repairDraft)
        model.applyRepair(draft)
        #expect(model.importJob == nil && studio.session == before, "a draft with no box rendered")

        draft.rumble = true
        model.applyRepair(draft)
        await until("the render ends") { model.importJob == nil }

        let files = ["c1", "c3"].map { studio.session.clip($0)?.clip.file }
        #expect(files.allSatisfy { $0 != nil && $0 != "f1" } && model.alert == nil, "\(files)")
        let text = L10n.repairSoundMany.format(2)
        #expect(heard.count(where: { $0 == text }) == 1, "VoiceOver hears the count once: \(heard)")
        let banners = ChromeState.reportBanners(model, studio)
        #expect(!banners.contains { $0.key.hasPrefix("repairReport") }, "a repair with no warning: \(banners)")
        try studio.undo()
        #expect(studio.session == before && !studio.canUndo, "one undo entry")
        await model.close()
    }

    /// Repair on a studio that became busy while the sheet was open (an agent level or an agent clip
    /// render) shows the busy alert, closes the sheet, changes no clip, and leaves the other job running.
    @Test func repairOnABusyStudioShowsTheBusyAlert() async throws {
        let (model, studio) = try await open()
        let before = studio.session
        model.timeline.selection = set("c1", "c3")
        for importing in [false, true] {
            let name = importing ? "an agent clip render" : "an agent level"
            model.run(.repairSound)
            var draft = try #require(model.repairDraft, "\(name): the item opened no sheet")
            draft.rumble = true
            let flags = ImportFlags()
            studio.transport =
                importing ? .importing(ImportRun(name: "agent", kind: .clipRender, flags: flags)) : .leveling

            model.applyRepair(draft)
            await until("the render ends") { model.importJob == nil }

            #expect(model.alert == .error(.busy), "\(name): \(String(describing: model.alert))")
            #expect(model.repairDraft == nil && model.repairReport == nil, "\(name): the sheet or a report shows")
            #expect(studio.session == before, "\(name): the apply changed the session")
            #expect(flags.isCancelled == false, "\(name): the apply cancelled the other job")
            studio.transport = .idle
            model.alert = nil
        }
        await model.close()
    }

    /// C8 f of the release-9-hardening run: a Preview whose task runs when the sheet is closed, after a
    /// click right before Cancel, plays nothing. Near input: with the sheet open, it plays.
    @Test func aRepairPreviewWithNoSheetPlaysNothing() async throws {
        let (model, studio) = try await open()
        var draft = RepairDraft(clips: ["c1"], sampleRate: studio.session.sampleRate, defaults: nil)
        draft.rumble = true
        try #require(model.repairDraft == nil)
        await model.previewRepair(draft, listen: .result)
        #expect(studio.effectPreviewState == .stopped, "a Preview plays with no sheet")

        model.repairDraft = draft
        await model.previewRepair(draft, listen: .result)
        #expect(studio.effectPreviewState == .playing, "\(studio.effectPreviewState)")
        model.cancelRepair()
        await model.close()
    }
}
