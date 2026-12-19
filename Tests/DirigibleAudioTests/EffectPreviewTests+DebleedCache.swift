import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The owner of the debleed analysis of a preview (decision 0087 D12): the render that takes it,
/// the sheet close and the key change that remove it, and the space check of its scratch
/// (criteria C12, C14, and C15 of the bleed-removal run).
extension EffectPreviewTests {
    /// A studio on `package` with `session`, on the test HAL.
    @MainActor static func studio(_ session: Session, _ package: URL) async throws -> Studio {
        try session.write(to: package)
        let studio = try await Studio.open(package)
        studio.environment = .test(TestHAL([]))
        return studio
    }

    /// A debleed analysis of `source` in a new scratch folder of `package`.
    static func made(_ source: DebleedSource, in package: URL) throws -> DebleedAnalysis {
        try debleedAnalysis(
            source.key.clips.map(\.id), source.debleed, of: source.session, in: package,
            scratch: makeDebleedScratch(in: package), progress: { _ in }, isCancelled: { false })
    }

    /// The run output WAVs in the scratch folder of `package` now.
    static func runOutputs(_ package: URL) -> Int {
        guard let name = try? Level.scratchFolders(package).first else { return 0 }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: package.appending(path: name).path)) ?? []
        return names.count { $0.hasSuffix(".wav") }
    }

    /// C15, plan gate 2 item 3: Reduce Bleed starts the render, and then the sheet closes. The render
    /// takes the analysis of the Preview, runs no analysis, and no scratch folder stays. The near
    /// input: a cancel of the render leaves the clip on its file and no scratch folder.
    @MainActor @Test func renderTakesCacheFromSheet() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        func reduce(cancel: Bool) async throws -> Result<ClipRenderReport, any Error> {
            try await studio.startEffectPreview(
                Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
            let render = Task { try await studio.renderClips(["take1-1-1"], request: Level.request()) { _ in } }
            let close = Task { await studio.closeEffectPreview() }
            if cancel { render.cancel() }
            await close.value
            return await render.result
        }

        let cancelled = try await reduce(cancel: true)
        let cancelledFolders = try Level.scratchFolders(package)
        let file = studio.session.clip("take1-1-1")?.clip.file
        let report = try await reduce(cancel: false).get()

        #expect(throws: StudioError.clipRender(.cancelled)) { try cancelled.get() }
        #expect(cancelledFolders.isEmpty && file == "take1-1-1")
        #expect(report.analyses == 0 && report.clips.map(\.clip) == ["take1-1-1"])
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// C15, plan gate 2 item 3: a sheet close with no render removes the scratch folder of the
    /// analysis before it returns. A key change removes the folder of the old key before the window
    /// of the new key plays. The near input: an open preview keeps its folder.
    @MainActor @Test func closedSheetRemovesCache() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let studio = try await Self.studio(session, package)
        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let open = try Level.scratchFolders(package)
        await studio.closeEffectPreview()
        let closed = try Level.scratchFolders(package)
        let (preview, short) = (Self.preview(package), try Self.short(session))
        preview.supersede(1)
        #expect(try await preview.play(Self.window(session, in: package), of: session, listen: .result, number: 1))
        let first = try Level.scratchFolders(package)
        preview.supersede(2)
        #expect(try await preview.play(Self.window(short, in: package), of: short, listen: .result, number: 2))
        let second = try Level.scratchFolders(package)

        #expect(open.count == 1 && closed.isEmpty && studio.effectPreviewState == .stopped)
        #expect(first.count == 1 && second.count == 1 && first != second)
        await studio.settle()
    }

    /// C12, C15: the analysis of a Preview is under the space check of the render scratch. A free
    /// space 1 byte under the stitched reference, e and y of two directions, the channel output, the
    /// run output WAV, and the 1 GB margin refuses the Preview with `space` and leaves no folder;
    /// a Preview after the space grows to the exact count plays. A Strength change removes the run
    /// output of the old Strength before it makes the new one, so the folder holds one at most.
    @Test func previewSpaceCountsScratch() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let needed = Int64(Level.bleed.mic.count) * (4 + 16 + 4 + 4) + diskMargin
        let free = OSAllocatedUnfairLock(initialState: needed - 1)
        let most = OSAllocatedUnfairLock(initialState: 0)
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate, freeBytes: { free.withLock { $0 } },
            addedStage: {
                let outputs = Self.runOutputs(package)
                most.withLock { $0 = max($0, outputs) }
                return TestStage()
            }, ended: { _ in })

        preview.supersede(1)
        await #expect(throws: StudioError.clipRender(.space(needed: needed, free: needed - 1))) {
            try await preview.play(Self.window(session, in: package), of: session, listen: .result, number: 1)
        }
        let refused = try Level.scratchFolders(package)
        free.withLock { $0 = needed }
        for (index, decibels) in [10, 12].enumerated() {
            preview.supersede(index + 2)
            let window = try Self.window(session, in: package, decibels: decibels)
            #expect(try await preview.play(window, of: session, listen: .result, number: index + 2))
        }

        #expect(refused.isEmpty)
        #expect(await preview.analyses == 2 && most.withLock { $0 } == 1)
    }

    /// C12, C14: a render that takes an analysis of its key counts only the scratch that it still
    /// writes, the channel output and the run output WAV, with the new WAV and the 1 GB margin.
    /// 1 byte under refuses with `space` and removes the analysis; the exact space renders with no
    /// analysis. The near input: with no analysis the same space refuses with the whole count.
    @Test func reusedAnalysisCountsOnlyOutputs() throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let frames = Int64(Level.bleed.mic.count)
        let needed = frames * (4 + 4) + frames * 3 + diskMargin
        let whole = frames * (4 + 16 + 4 + 4) + frames * 3 + diskMargin
        func render(free: Int64, _ analysis: DebleedAnalysis?) -> Result<ClipRenderOutcome, ClipRenderError> {
            Result { () throws(ClipRenderError) in
                try renderRequest(
                    ["take1-1-1"], request: Level.request(), of: session, in: package, freeBytes: { free },
                    isDownloaded: { _ in true }, analysis: analysis)
            }
        }
        let source = try #require(Self.window(session, in: package).debleed)

        let under = render(free: needed - 1, try Self.made(source, in: package))
        let underFolders = try Level.scratchFolders(package)
        let unreused = render(free: needed, nil)
        let exact = render(free: needed, try Self.made(source, in: package))

        #expect(throws: ClipRenderError.space(needed: needed, free: needed - 1)) { try under.get() }
        #expect(throws: ClipRenderError.space(needed: whole, free: needed)) { try unreused.get() }
        #expect((try? exact.get())?.analyses == 0, "\(exact)")
        let folders = try Level.scratchFolders(package)
        #expect(underFolders.isEmpty && folders.isEmpty)
    }

    /// The take 1 mic clip split into the clips `a` and `b`, with `a` on the debleed level of
    /// `Level.request()`, so the render plan of that request on both clips leaves `a` unchanged.
    static func halves() throws -> (session: Session, package: URL) {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        var session = fixture.session
        let take = try #require(session.clip("take1-1-1")?.clip)
        let half = Frames(take.length.count / 2)
        try session.removeClips(["take1-1-1"])
        try session.place(Clip(id: "a", file: "take1-1-1", start: take.start, offset: 0, length: half), on: "mic")
        try session.place(
            Clip(id: "b", file: "take1-1-1", start: take.start + half, offset: half, length: take.length - half),
            on: "mic")
        session = try Level.render(["a"], of: session, in: package).session
        try #require(session.clip("a")?.clip.file != "take1-1-1")
        return (session, package)
    }

    /// C14, code gate 2 item 8: Reduce Bleed on two clips, one of them already on the debleed level
    /// of the request. The render plan leaves that clip unchanged, so the Preview key holds only the
    /// other clip, and the render takes the Preview analysis and runs none. Fail: the key holds both
    /// clips, and the render runs a second analysis.
    @Test func unchangedClipStaysOutOfPreviewKey() async throws {
        let (session, package) = try Self.halves()
        let request = try Level.request().resolved(["a", "b"], in: session, package: package)
        let window = try previewWindow(of: "b", among: ["a", "b"], request: request, playhead: .zero, in: session)
        let analysis = try await Self.analysis(Self.preview(package), window, of: session)

        let outcome = try renderRequest(
            ["a", "b"], request: Level.request(), of: session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true }, analysis: analysis)

        #expect(outcome.unchanged == ["a"] && outcome.clips.map(\.clip) == ["b"])
        #expect(outcome.analyses == 0)
    }
}
