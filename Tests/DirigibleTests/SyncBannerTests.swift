import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criteria C20 and C21 of decision 0076: the result banner and the no-match banner of Tools > Sync Clip
/// to Track..., on the package of `syncWindowPackage`.
@Suite(.serialized) @MainActor struct SyncBannerTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open(unrelated: Bool = false) async throws -> (SessionWindow, Studio) {
        let url = try await syncWindowPackage(in: folder.url, unrelated: unrelated)
        let (model, studio, _, _) = try await openLanes(app, url)
        return (model, studio)
    }

    func moved(
        lag: Int, drift: SyncDrift = .spread(0), headCut: Int = 0, replaced: [String] = []
    ) -> SyncMoved {
        SyncMoved(lag: Frames(lag), drift: drift, headCut: Frames(headCut), replaced: replaced, rate: 48_000)
    }

    func bannerText(_ moved: SyncMoved) -> String { moved.text(text: englishText, locale: usLocale) }

    func cutText(_ moved: SyncMoved) -> String { moved.cutText(text: englishText, locale: usLocale) }

    /// The result sentences, then the sentences to check of both rows: the whole text of a sync.
    func text(_ moved: SyncMoved) -> String {
        let done = moved.doneText(text: englishText, locale: usLocale)
        let checks = [moved.notCorrected ? bannerText(moved) : nil, moved.cuts ? cutText(moved) : nil].compactMap { $0 }
        return checks.isEmpty ? done : done + " " + checks.joined(separator: " ")
    }

    /// C9 (k): a sync that replaces audio of another clip shows a warning banner with Undo. The banner
    /// holds the sentence to check and not the move.
    @Test func aSyncThatReplacesAudioShowsTheWarningWithUndo() async throws {
        let url = try await syncWindowPackage(in: folder.url, neighbor: true)
        let (model, studio, _, _) = try await openLanes(app, url)
        var draft = try #require(SyncDraft(clip: "C", in: studio.session))
        draft.correctsDrift = false

        await model.sync(draft)

        let banner = try #require(model.syncReport?.banner, "no banner")
        guard case .syncMoved(let moved, let revision?, _) = banner else {
            Issue.record("no banner with Undo: \(banner)")
            return
        }
        #expect(banner.kind == .warning, "\(banner.kind)")
        let rows = ChromeState.reportBanners(model, studio).filter { $0.key.hasPrefix("syncCut") }
        #expect(rows.isEmpty, "\(rows)")
        #expect(bannerText(moved) == "The move replaced audio of r.", "\(bannerText(moved))")
        #expect(model.canUndoAgentEdit(revision: revision))
        await model.close()
    }

    /// C20: Undo on the banner puts the clip back in one step and hides the banner.
    @Test func undoOnTheResultUndoesTheSync() async throws {
        let (model, studio) = try await open()
        let before = studio.session
        let draft = try #require(SyncDraft(clip: "C", in: studio.session))
        await model.sync(draft)
        #expect(studio.session.clip("C")?.clip.start == 960_000)
        guard case .syncMoved(let moved, let revision?, _) = try #require(model.syncReport?.banner) else {
            Issue.record("no result banner")
            return
        }
        #expect(moved.outcome == .notCorrected(.clipTooShort), "\(moved)")
        #expect(model.canUndoAgentEdit(revision: revision))

        model.undoAgentEdit(revision: revision)

        #expect(studio.session == before && !studio.canUndo, "the undo is not one step")
        #expect(ChromeState.reportBanners(model, studio).isEmpty)
        await model.close()
    }

    /// Sync on a studio that became busy while the sheet was open (an agent job) shows the busy alert,
    /// moves nothing, keeps the selection, and leaves the other job running.
    @Test func aSyncOnABusyStudioShowsTheBusyAlert() async throws {
        let (model, studio) = try await open()
        model.timeline.selection = .clips(ClipSet("C"))
        let before = studio.session
        let draft = try #require(SyncDraft(clip: "C", in: studio.session))
        studio.transport = .leveling

        await model.sync(draft)

        #expect(model.alert == .error(.busy), "\(String(describing: model.alert))")
        #expect(model.syncReport == nil && model.syncProgress == nil && studio.transport == .leveling)
        #expect(studio.session == before && model.timeline.selection == .clips(ClipSet("C")))
        studio.transport = .idle
        model.alert = nil
        await model.close()
    }
}
