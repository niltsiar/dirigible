import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The delayed banner of the blocking window jobs (decision 0040, `ui-panel.md` item 1): a job that
/// ends before the banner wait shows no banner and announces no banner text. A job that runs past
/// the wait shows the banner, and VoiceOver hears its text, if the job has one. The end of the job
/// clears the banner. The paste and the split have their pins in `SessionPasteWindowTests` and
/// `SplitStereoWindowTests`; this suite pins the clip render, the favorite add, and the session
/// import.
@Suite(.serialized) @MainActor struct BlockingJobBannerTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    /// Runs `first` with the wait closed and no hold: the job ends before the wait, so the text of
    /// the banner is not heard. Then runs `second` with a hold on the first import step: the banner
    /// stays hidden until the test ends the wait, then shows and announces `banner` (nothing, for
    /// nil), and the end of the job clears it.
    func pinTheBanner(
        _ model: SessionWindow, _ studio: Studio, banner: String?, first: () throws -> Void,
        second: () throws -> Void
    ) async rethrows {
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        // The wait ends only when the test says so, so a loaded suite cannot pass 0.5 s on the
        // wall clock before the asserts.
        let release = EventGate()
        defer { release.open() }
        model.bannerWait = { await release.wait() }

        try first()
        await until("the short job ends") { model.importJob == nil }
        if let banner { #expect(!heard.contains(banner), "a short job announces no banner: \(heard)") }
        heard = []

        let (entered, hold) = (LockedFlag(), DispatchSemaphore(value: 0))
        defer { hold.signal() }
        studio.environment.importStep = {
            guard !entered.value else { return }
            entered.value = true
            hold.wait()
        }
        try second()
        await until("the job holds") { entered.value }
        #expect(model.importJob?.visible == false && heard.isEmpty, "no banner before the wait ends: \(heard)")
        release.open()
        await until("the banner shows after the wait") { model.importJob?.visible == true }
        #expect(heard == (banner.map { [$0] } ?? []), "\(heard)")
        hold.signal()
        await until("the job ends") { model.importJob == nil }
    }

    /// A banner task shows the banner only of the job that started it. The first job ends with no
    /// cancel of its banner task and a second job starts. The end of the wait of the first job must
    /// not show the banner of the second job or announce it.
    @Test func theWaitOfAnEndedJobShowsNoBannerOfTheNextJob() async throws {
        let app = AppDelegate(recordings: nil)
        let (model, _, _, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 1, seconds: 1))
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        let gates = [EventGate(), EventGate()]
        defer {
            for gate in gates { gate.open() }
        }
        var waits = (started: 0, ended: 0)
        model.bannerWait = {
            let gate = gates[waits.started]
            waits.started += 1
            await gate.wait()
            waits.ended += 1
        }

        model.startDelayedBanner(announcing: "first")
        model.importJob = nil
        model.startDelayedBanner(announcing: "second")
        gates[0].open()
        await until("the wait of the first job ends") { waits.ended == 1 }
        #expect(model.importJob?.visible == false && heard.isEmpty, "the first wait shows no banner: \(heard)")

        gates[1].open()
        await until("the wait of the second job ends") { waits.ended == 2 }
        #expect(model.importJob?.visible == true && heard == ["second"], "\(heard)")
        model.importJob = nil
        await model.close()
    }

    /// A clip render, as Reduce Noise and Repair Sound run it: the banner shows after the wait and
    /// announces nothing.
    @Test func aClipRenderShowsItsBannerOnlyAfterTheWait() async throws {
        let app = AppDelegate(recordings: nil)
        let (model, studio, _, _) = try await openLanes(
            app, try await ReduceNoiseWindowTests.rolesPackage(in: folder.url))
        func select(_ clip: ClipID) { model.timeline.selection = ClipSet([clip]).map { .clips($0) } ?? .none }

        try await pinTheBanner(
            model, studio, banner: nil,
            first: {
                select("c1")
                try model.reduceNoiseFromSheet()
            },
            second: {
                select("c2")
                try model.reduceNoiseFromSheet()
            })
        #expect(model.alert == nil)
        await model.close()
    }

    /// An add to Favorites: the banner of an import with the text `L10n.favoritesBanner`.
    @Test func aFavoriteAddShowsItsBannerOnlyAfterTheWait() async throws {
        let store = folder.url.appending(path: "Favorites.dirigible")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        var favorites = Session(sampleRate: 48_000)
        _ = try favorites.addBin(named: "Favorites")
        try favorites.write(to: store)
        let app = AppDelegate(recordings: nil, favorites: store)
        let parent = folder.url.appending(path: "a")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let package = try await timelinePackage(in: parent, tracks: 2, seconds: 2, audio: true)
        let (model, studio, _, _) = try await openLanes(app, package)
        func select() { model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])) }

        await pinTheBanner(
            model, studio, banner: L10n.favoritesBanner.text,
            first: {
                select()
                model.addToFavorites()
            },
            second: {
                select()
                model.addToFavorites()
            })
        #expect(model.alert == nil)
        await model.close()
    }

    /// An import of another session: the banner of an import with the name of the source.
    @Test func aSessionImportShowsItsBannerOnlyAfterTheWait() async throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        let parent = folder.url.appending(path: "source")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let source = try await timelinePackage(in: parent, tracks: 3, seconds: 2, audio: true)
        FileManager.default.createFile(atPath: source.appending(path: ".lock").path, contents: nil)
        let app = AppDelegate(recordings: nil)
        let model = await app.open(try await timelinePackage(in: folder.url, tracks: 2, seconds: 2, audio: true))
        let studio = try #require(await model.opened() ? model.studio : nil)
        await until("the window shows the lanes") { model.timelineView?.window != nil && model.timeline.visible != nil }

        await pinTheBanner(
            model, studio, banner: L10n.importBanner.format("timeline"),
            first: { model.startSessionImport(source, markers: false) },
            second: { model.startSessionImport(source, markers: false) })
        #expect(model.alert == nil)
        await model.close()
    }
}
