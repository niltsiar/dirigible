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
