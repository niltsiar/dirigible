import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The banner of a Reduce Bleed run (decision 0087 D8, criteria C15 and C19), on the package of
/// `ReduceBleedWindowTests`: the counts of the clips of a run, the finding of a run with no Preview,
/// and the alert of a fault that the sheet shows before a run.
@Suite(.serialized) @MainActor struct ReduceBleedBannerTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio) {
        let (model, studio, _, _) = try await openLanes(app, try await ReduceBleedWindowTests.package(in: folder.url))
        return (model, studio)
    }

    func report(rendered: [ClipID], skipped: [ClipID: DebleedSkip] = [:], unchanged: [ClipID] = [])
        -> ClipRenderReport
    {
        ClipRenderReport(
            clips: rendered.map { RenderedClip(clip: $0, file: "f2") }, treatment: Treatment(.rumble(.standard)),
            unchanged: unchanged, repairs: [:], skipped: skipped)
    }

    func banner(_ model: SessionWindow, _ studio: Studio) -> WindowBanner? {
        ChromeState.reportBanners(model, studio).first { $0.key.hasPrefix("debleedReport") }
    }

    /// C19: a run that changed clips shows the counts in a banner: info when each clip was reduced,
    /// and a warning with the skipped counts when a clip had no guest speech or overlapped another
    /// clip. Fail: no banner, a banner with no count of the skipped clips, and a warning for a clean run.
    @Test func theBannerNamesTheCountsOfTheRun() async throws {
        let (model, studio) = try await open()
        let clean = report(rendered: ["c1", "c2"])
        model.showDebleedReport(clean, revision: studio.sessionRevision)
        let shown = try #require(banner(model, studio))
        #expect(shown.text == L10n.debleedResult(reduced: 2, noGuest: 0, overlap: 0) && shown.kind == .info)

        model.showDebleedReport(
            report(rendered: ["c1", "c2"], skipped: ["c3": .noPair, "c4": .overlap]), revision: studio.sessionRevision)
        let skipped = try #require(banner(model, studio))
        #expect(skipped.text == L10n.debleedResult(reduced: 2, noGuest: 1, overlap: 1) && skipped.kind == .warning)
        #expect(skipped.key != shown.key, "each run has its own banner key")
        #expect(
            skipped.text.contains(L10n.debleedNoGuestOne.text) && skipped.text.contains(L10n.debleedOverlapOne.text))
        await model.close()
    }

    /// C19, code gate 1 item 6: a run that kept each clip as it was shows a warning with the count of 0
    /// reduced clips and the count of each reason. Fail: no banner.
    @Test func aRunThatSkipsEachClipNamesTheCounts() async throws {
        let (model, studio) = try await open()
        model.showDebleedReport(
            report(rendered: [], skipped: ["c1": .noPair, "c2": .overlap]), revision: studio.sessionRevision)
        let shown = try #require(banner(model, studio))
        #expect(shown.text == L10n.debleedResult(reduced: 0, noGuest: 1, overlap: 1) && shown.kind == .warning)
        #expect(shown.text.contains(L10n.debleedNoGuestOne.text) && shown.text.contains(L10n.debleedOverlapOne.text))
        await model.close()
    }

    /// C1 n of run 2026-12-23-release-9-hardening: a Repair Sound that keeps a clip whose stored bleed
    /// level has no reference left shows a warning with the skip, and no count of a bleed reduction. The
    /// near input: a repair that skips no clip shows no such banner. Fail: no word on the kept clip.
    @Test func aRepairThatSkipsAClipShowsTheSkip() async throws {
        let (model, studio) = try await open()
        model.showRepairReport(report(rendered: ["c2"]), revision: studio.sessionRevision)
        #expect(banner(model, studio) == nil)

        for rendered in [["c2"], []] as [[ClipID]] {
            model.debleedReport = nil
            model.showRepairReport(
                report(rendered: rendered, skipped: ["c1": .noPair]), revision: studio.sessionRevision)
            let shown = try #require(banner(model, studio), "\(rendered)")
            #expect(shown.text == L10n.debleedNoGuestOne.text && shown.kind == .warning, "\(rendered): \(shown.text)")
        }
        await model.close()
    }

    /// The skip banner of a Repair Sound goes when the next Repair Sound starts, so a repair that skips
    /// nothing shows no skip of an earlier run.
    @Test func theNextRepairTakesTheSkipBannerAway() async throws {
        let (model, studio) = try await open()
        model.showRepairReport(report(rendered: [], skipped: ["c1": .noPair]), revision: studio.sessionRevision)
        try #require(banner(model, studio) != nil)
        var draft = RepairDraft(clips: ["c1"], sampleRate: studio.session.sampleRate, defaults: nil)
        draft.rumble = true

        model.applyRepair(draft)

        #expect(model.importJob != nil && model.debleedReport == nil, "the skip of the earlier repair stays")
        await until("the render ends") { model.importJob == nil }
        await model.close()
    }

    /// C19: a run that needed no change says so, and a banner shows only at the session revision of its
    /// run. Fail: a banner after a later edit.
    @Test func theBannerSaysNothingToChangeAndLeavesWithTheNextEdit() async throws {
        let (model, studio) = try await open()
        model.showDebleedReport(report(rendered: [], unchanged: ["c1"]), revision: studio.sessionRevision)
        #expect(banner(model, studio)?.text == L10n.denoiseUnchanged.text)

        try studio.edit(ripple: false) { (session: inout Session) throws(SessionError) in
            try session.setRole(.dialogue, tracks: ["t1"])
        }
        #expect(banner(model, studio) == nil, "the next change of the session hides it")
        await model.close()
    }

    /// C19: the alignment finding of a run with no Preview shows in the banner, as a warning, and no
    /// alert shows. A fault that the sheet shows before a run (a clip with no take time) is no finding.
    /// Fail: an alert for "no bleed found".
    @Test func aFindingShowsInTheBannerAndAStaticFaultDoesNot() async throws {
        let (model, studio) = try await open()
        #expect(model.showDebleedFinding(.clipRender(.debleed(.noBleed))))
        let finding = try #require(banner(model, studio))
        #expect(finding.text == L10n.sheetDebleedNoBleed.text && finding.kind == .warning)
        #expect(model.alert == nil)

        model.debleedReport = nil
        #expect(!model.showDebleedFinding(.clipRender(.debleed(.noTakeTime(clip: "c1")))))
        #expect(!model.showDebleedFinding(.busy))
        #expect(banner(model, studio) == nil)
        await model.close()
    }

    /// C15: Reduce Bleed of the sheet on a clip with no take time closes the sheet, shows the alert with
    /// the text of the refusal, and shows no banner. Fail: a sheet that stays open and a run that stays.
    @Test func theApplyOfAClipWithNoTakeTimeShowsTheAlert() async throws {
        let (model, studio) = try await open()
        model.timeline.selection = ClipSet(["c1"]).map { .clips($0) } ?? .none
        model.run(.reduceBleed)
        let draft = try #require(model.debleedDraft)

        model.applyDebleed(draft)

        await until("the run ends") { model.importJob == nil && model.alert != nil }
        #expect(
            model.alert == .error(.clipRender(.debleed(.noTakeTime(clip: "c1")))), "\(String(describing: model.alert))")
        #expect(model.debleedDraft == nil && banner(model, studio) == nil)
        await model.close()
    }
}
