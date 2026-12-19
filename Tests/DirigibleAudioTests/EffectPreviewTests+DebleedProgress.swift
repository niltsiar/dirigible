import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The progress and the Cancel of the debleed analysis of a Preview (decision 0087, Preview; UI
/// panel Q6): the sheet shows the step and the fraction of the analysis, and its Cancel stops the
/// job and removes its folder (criterion C15 of the bleed-removal run).
extension EffectPreviewTests {
    static let steps: [DebleedStep] = [.lag, .drift, .directions, .reduce]

    /// Starts the Preview of the take 1 mic clip in `studio`.
    @MainActor static func startPreview(_ studio: Studio) -> Task<Void, any Error> {
        Task {
            try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        }
    }

    /// Yields on the main actor until `condition` holds, up to the hang bound. True when it holds.
    @MainActor static func untilOnMain(_ message: String, _ condition: () -> Bool) async -> Bool {
        var wait = BoundedWait("untilOnMain", message)
        defer { wait.end() }
        while !condition() {
            guard !wait.isPastBound else {
                wait.fail()
                return false
            }
            wait.report()
            await Task.yield()
        }
        return true
    }

    /// C15: the studio value of the sheet gives each step of the analysis in order, then the step of
    /// the run outputs pass. The analysis and the pass each have a fraction that never falls and ends
    /// at 1. The value goes when the loop plays. The near input: with no Cancel, the render takes the
    /// analysis and runs none.
    @MainActor @Test func previewProgressRisesToOne() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        let kept = OSAllocatedUnfairLock<[DebleedProgress]>(initialState: [])
        studio.environment.effectPreviewAnalyzed = { value in kept.withLock { $0.append(value) } }

        try await Self.startPreview(studio).value
        let (state, afterPlay) = (studio.effectPreviewState, studio.effectPreviewAnalysis)
        let report = try await studio.renderClips(["take1-1-1"], request: Level.request()) { _ in }

        let seen = kept.withLock { $0 }
        let order = seen.map { Self.steps.firstIndex(of: $0.step)! }
        #expect(state == .playing && afterPlay == nil)
        #expect(Set(seen.map(\.step)) == Set(Self.steps) && order == order.sorted(), "\(seen)")
        let analysis = seen.filter { $0.step != .reduce }.map(\.fraction)
        let reduce = seen.filter { $0.step == .reduce }.map(\.fraction)
        #expect(analysis == analysis.sorted() && analysis.last == 1, "\(seen)")
        #expect(reduce == reduce.sorted() && reduce.last == 1, "\(seen)")
        #expect(report.analyses == 0)
        await studio.settle()
    }

    /// C15: a Strength change keeps the analysis, so the sheet value gives only the step of the run
    /// outputs pass, with a fraction that never falls and ends at 1.
    @MainActor @Test func strengthChangeReportsOnlyReduce() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        try await Self.startPreview(studio).value
        let kept = OSAllocatedUnfairLock<[DebleedProgress]>(initialState: [])
        studio.environment.effectPreviewAnalyzed = { value in kept.withLock { $0.append(value) } }

        let louder = try #require(ClipRenderRequest([.debleed(reference: nil, decibels: 12)]))
        try await studio.startEffectPreview(louder, of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let seen = kept.withLock { $0 }
        let analyses = await studio.effectPreview.engine?.analyses

        #expect(Set(seen.map(\.step)) == [.reduce] && seen.last?.fraction == 1, "\(seen)")
        #expect(seen.map(\.fraction) == seen.map(\.fraction).sorted(), "\(seen)")
        #expect(studio.effectPreviewState == .playing && analyses == 1)
        await studio.settle()
    }

    /// C15: a Cancel while the analysis job runs (held in its space check) is the studio stop of the
    /// sheet: it stops the job, removes its folder, and leaves no analysis in the studio or in the
    /// preview, and no step shows after it. The next Preview runs a new analysis and plays.
    @MainActor @Test func cancelDuringAnalysisRemovesIt() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)
        let studio = held.studio
        let shown = OSAllocatedUnfairLock<[DebleedProgress]>(initialState: [])
        studio.environment.effectPreviewAnalyzed = { value in shown.withLock { $0.append(value) } }
        let runningAtCancel = !held.stop.withLock { $0 }

        let close = Task { await studio.closeEffectPreview() }
        await untilHolds("the Cancel did not stop the analysis") { held.stop.withLock { $0 } }
        gate.open()
        await close.value
        try await held.preview.value
        let engine = try #require(studio.effectPreview.engine)
        let (folders, slot) = (try Level.scratchFolders(held.package), await engine.debleed?.key)
        let stopped = (studio.effectPreviewAnalysis, studio.effectPreviewState, shown.withLock { $0 })
        try await Self.startPreview(studio).value
        let analyses = await engine.analyses

        #expect(runningAtCancel && folders.isEmpty && slot == nil, "\(folders)")
        #expect(stopped.0 == nil && stopped.1 == .stopped && stopped.2.isEmpty, "\(stopped.2)")
        #expect(studio.effectPreviewState == .playing && analyses == 2)
        await studio.settle()
    }

    /// C15, code gate 2 item 2: while the render waits for the Preview job that it took, the banner
    /// value moves with the analysis of the job. The render work is held at its first block, after
    /// the wait, so each value that the banner has then came during the wait. Fail: no value.
    @MainActor @Test func handOffWaitMovesTheBanner() async throws {
        let (gate, work) = (Gate(), Gate())
        defer {
            gate.open()
            work.open()
        }
        let held = try await Self.heldAnalysis(gate)
        held.studio.environment.importStep = { work.waitOnce() }
        let shown = OSAllocatedUnfairLock<[Double]>(initialState: [])

        let render = Task {
            try await held.studio.renderClips(["take1-1-1"], request: Level.request()) { value in
                shown.withLock { $0.append(value) }
            }
        }
        _ = await Self.untilOnMain("the render took nothing") { held.studio.effectPreview.taking != nil }
        _ = await held.studio.effectPreview.taking?.value
        gate.open()
        await work.entered()
        let during = shown.withLock { $0 }
        work.open()
        let report = try await render.value
        _ = try? await held.preview.value

        #expect(Set(during).count >= 2 && during.allSatisfy { (0...0.4).contains($0) }, "\(during)")
        #expect(report.analyses == 0)
        await held.studio.settle()
    }

    /// C15: a Cancel in each step of the analysis (the job held in that step) leaves no scratch
    /// folder and no analysis in the preview, and the next window runs a new analysis and plays.
    @Test(arguments: [DebleedStep.lag, .drift, .directions]) func cancelInStepLeavesNoAnalysis(step: DebleedStep)
        async throws
    {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let gate = Gate()
        defer { gate.open() }
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate,
            progress: { if $0.step == step { gate.waitOnce() } }, ended: { _ in })
        let window = try Self.window(session, in: package)

        preview.supersede(1)
        let play = Task { try await preview.play(window, of: session, listen: .result, number: 1) }
        await gate.entered()
        let stop = try #require(await preview.debleed?.stop)
        preview.supersede(2)
        let removal = Task { await preview.removeAnalysis(2) }
        #expect(await Self.until { stop.withLock { $0 } })
        gate.open()
        await removal.value
        let dropped = try await play.value
        let (folders, slot) = (try Level.scratchFolders(package), await preview.debleed?.key)
        preview.supersede(3)
        let replayed = try await preview.play(window, of: session, listen: .result, number: 3)
        let analyses = await preview.analyses

        #expect(!dropped && folders.isEmpty && slot == nil, "\(folders)")
        #expect(replayed && analyses == 2)
    }
}
