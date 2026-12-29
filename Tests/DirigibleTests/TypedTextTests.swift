import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// A text that the user types in a field is in the session, also when a job, a command, a close, a
/// quit, or an agent edit comes before the end of the edit (run 2026-12-29-typed-text).
@Suite(.serialized) @MainActor struct TypedTextTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    let app: AppDelegate
    let hal = CountingHAL()

    init() throws {
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// The window of a 10 s package: t1 (dialogue) and t2 (music) have a clip of noise.
    func open(in app: AppDelegate? = nil) async throws -> (SessionWindow, Studio, NSWindow) {
        let url = try await timelinePackage(in: folder.url, tracks: 2, seconds: 10, noise: true, device: "duo")
        var session = try Session(contentsOf: url)
        try session.setRole(.dialogue, tracks: ["t1"])
        try session.setRole(.music, tracks: ["t2"])
        try session.write(to: url)
        let (model, studio, window, _) = try await openLanes(app ?? self.app, url)
        return (model, studio, window)
    }

    /// A square PNG in the test folder.
    func image() throws -> URL {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let url = folder.url.appending(path: "cover.png")
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    enum JobStart: CaseIterable { case scan, image, sync, duck, archive, take }

    /// The text that the row of `start` types, as the session holds it.
    func saved(_ start: JobStart, _ studio: Studio) -> String? {
        switch start {
        case .image: studio.session.episode.title?.text
        case .duck: studio.session.track("t1")?.eq.highPass.map { "\($0.hertz)" }
        case .scan, .sync, .archive, .take: studio.session.track("t1")?.name
        }
    }

    /// Undoes the `jobs` entries of the job, then the one entry of the typed text.
    func expectOneEntry(of start: JobStart, typed: String, old: String?, jobs: Int, _ model: SessionWindow) throws {
        let studio = try #require(model.studio)
        for _ in 0..<jobs { model.undo() }
        #expect(saved(start, studio) == typed, "the entry of the text is not below the one of the job")
        model.undo()
        #expect(saved(start, studio) == old && !studio.canUndo, "the text is not one undo entry")
    }

    /// C1 to C3: each start of a job or a take that comes while a text is typed saves the text first.
    @Test(arguments: JobStart.allCases) func eachJobStartSavesTheTypedText(_ start: JobStart) async throws {
        if start == .sync { return try await syncAgainSavesTheTypedName() }
        let (model, studio, window) = try await open()
        switch start {
        case .scan:
            model.drafts["t1"] = "Ana"
            await model.scanSilences()
            #expect(model.silences.review != nil, "no scan ran")
            #expect(saved(start, studio) == "Ana")
            try expectOneEntry(of: start, typed: "Ana", old: "T1", jobs: 0, model)
        case .image:
            if !model.showsInspector { model.toggleInspector() }
            model.selectInspectorTab(.episode)
            model.typeEpisode("Pilot", in: .title)
            model.setArtwork(try image())
            await model.importJob?.task?.value
            #expect(studio.session.episode.artwork != nil, "no image: \(String(describing: model.alert))")
            #expect(saved(start, studio) == "Pilot")
            try expectOneEntry(of: start, typed: "Pilot", old: nil, jobs: 1, model)
        case .duck:
            model.startDuck()
            let draft = try #require(model.duckDraft, "the item opened no sheet")
            model.detailsDrafts["t1"] = [.highPass: .highPass(hertz: 150)]
            await model.duck(draft)
            #expect(studio.session.clip("c2")?.clip.envelope.isEmpty == false, "the music does not duck")
            #expect(saved(start, studio) == "150")
            try expectOneEntry(of: start, typed: "150", old: nil, jobs: 1, model)
        case .archive:
            let archiving = Task { await model.confirmArchive(studio) }
            await until("the archive question shows") { window.attachedSheet != nil }
            model.drafts["t1"] = "Ana"
            try await ArchiveWindowTests().confirm(in: window)
            await archiving.value
            #expect(studio.isArchived, "no archive ran: \(String(describing: model.alert))")
            #expect(try Session(contentsOf: studio.url).track("t1")?.name == "Ana")
        case .take:
            studio.environment = hal.environment
            let granted = OSAllocatedUnfairLock(initialState: false)
            studio.environment.microphoneAccess = { granted.withLock { $0 } ? nil : .notDetermined }
            model.requestMicrophoneAccess = { [weak model] in
                model?.drafts["t1"] = "Ana"
                granted.withLock { $0 = true }
                return true
            }
            #expect(await model.startTake(armed: ["t1"], playhead: nil) == .started(take: 1))
            #expect(saved(start, studio) == "Ana")
            await hal.feed(seconds: 0.5)
            await model.stop()
            await until("the take finalizes") { studio.transport == .idle }
            try expectOneEntry(of: start, typed: "Ana", old: "T1", jobs: 1, model)
        case .sync: break
        }
        await model.close()
    }

    /// The Sync row. The second sync starts from the banner of the first one, which found no match. The
    /// banner of the second one shows at its end: a save after the job would hide it.
    func syncAgainSavesTheTypedName() async throws {
        let url = try await syncWindowPackage(in: folder.url, unrelated: true)
        let (model, studio, _, _) = try await openLanes(app, url)
        var first = try #require(SyncDraft(clip: "C", in: studio.session))
        first.correctsDrift = false
        await model.sync(first)
        guard case .syncNoMatch(let clip, let track, _, _, let drift, _) = model.syncReport?.banner else {
            Issue.record("no banner of no match: \(String(describing: model.syncReport))")
            return
        }
        model.openSyncSheet(for: clip, after: track, correctsDrift: drift)
        let again = try #require(model.syncDraft, "the banner opened no sheet")
        model.drafts["t1"] = "Ana"

        await model.sync(again)

        #expect(saved(.sync, studio) == "Ana")
        let banners = ChromeState.reportBanners(model, studio).map(\.key)
        #expect(banners == ["syncNoMatch.2"], "\(banners)")
        try expectOneEntry(of: .sync, typed: "Ana", old: "Host", jobs: 0, model)
        await model.close()
    }

    /// C6: a close during a job that started after the typing keeps the typed name on the disk.
    @Test func aCloseDuringAScanKeepsTheTypedName() async throws {
        let (model, studio, _) = try await open()
        let url = studio.url
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.beforeFinalize = { await gate.wait() }
        model.drafts["t1"] = "Ana"
        let scan = Task { await model.scanSilences() }
        await gate.entered()
        let close = Task { await model.close() }
        await until("the close waits for the scan") {
            if case .closing = model.phase { true } else { false }
        }

        gate.open()
        await scan.value
        await close.value

        #expect(try Session(contentsOf: url).track("t1")?.name == "Ana")
    }

    /// The near input of C1 and C2: a scan with no typed text adds no undo entry, and a refused Episode
    /// text stays in its field.
    @Test func aScanWithNoTypedTextAddsNoUndoEntry() async throws {
        let (model, studio, _) = try await open()
        await model.scanSilences()
        #expect(model.silences.review != nil && !studio.canUndo)

        if !model.showsInspector { model.toggleInspector() }
        model.selectInspectorTab(.episode)
        model.typeEpisode("0", in: .number)
        model.commitEpisode()
        let refused = EpisodeDraft(field: .number, shown: "", text: "0", refused: true)
        #expect(model.episodeDraft == refused, "\(String(describing: model.episodeDraft))")
        model.silences.review = nil
        await model.scanSilences()
        #expect(model.silences.review != nil, "the refused text stops the scan")
        #expect(model.episodeDraft == refused && !studio.canUndo, "\(String(describing: model.episodeDraft))")
        model.episodeDraft = nil
        await model.close()
    }
}
