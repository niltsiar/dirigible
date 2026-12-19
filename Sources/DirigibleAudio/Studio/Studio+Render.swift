import DirigibleCore
import Foundation
import os

/// The end of a clip render: each moved clip with its new file, the treatment of the request, and
/// each clip that needed no render (decision 0057). `repairs` holds the de-clip result of each
/// clip of a run with a de-clip (decision 0064).
public struct ClipRenderReport: Sendable {
    public let clips: [RenderedClip]
    public let treatment: Treatment
    public let unchanged: [ClipID]
    package let repairs: [ClipID: ClipRepair]
    /// The debleed analyses that the render ran: 0 when it took the analysis of the preview.
    package var analyses = 0
    /// The clips of a debleed level that keep their file, with the reason (decision 0087 D4).
    package var skipped: [ClipID: DebleedSkip] = [:]
}

extension Studio {
    /// Renders the clips `clips` for `request` with `renderRequest` (decisions 0054 and 0057): new
    /// WAVs in `Clips/`, and the clips move onto them. It saves `session.xml` and records one undo
    /// entry with `agent`. It is a blocking run, as a split (`blockingRun`): the Player stops, and
    /// `.busy` during a take, a pending take, an import, a paste or split run, or `settle()`. A
    /// request that needs no render on the session of its turn gives each clip in `unchanged`, with
    /// no save and no undo entry. A cancel of the calling task or of the
    /// banner throws `.clipRender(.cancelled)`, and a take in another studio `.clipRenderYielded`.
    /// Then the renamed WAVs go. A throw changes nothing in memory; after a failed save, the WAVs
    /// stay as unused files. Undo keeps them. `progress` and `importProgress` get the fraction on
    /// the main actor. A debleed request takes the analysis of the effect preview before its first
    /// await, also with its job still running: the render waits for the job, a cancel of the render
    /// stops it, and the render removes the analysis at each end (decision 0087 D12). An analysis
    /// that the render cannot use (another request, or a key with a level under the debleed level)
    /// stops and goes before the work.
    public func renderClips(
        _ clips: [ClipID], request: ClipRenderRequest, agent: AgentName? = nil,
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws(StudioError) -> ClipRenderReport {
        let environment = environment
        let taken = takeEffectPreviewAnalysis(for: request) { [weak self] fraction in
            // The analysis takes 40 % of the bar, as in `renderLevels`.
            let value = fraction * 0.4
            if let flags = self?.importRun?.flags { self?.importProgressed(flags, value) }
            progress(value)
        }
        let taking = OSAllocatedUnfairLock(initialState: taken)
        // A refusal before the work leaves the taken analysis here.
        defer {
            effectPreview.handOff = nil
            if let left = taking.withLock({ $0.take() }) {
                Task { @concurrent in
                    guard let slot = await left.value else { return }
                    slot.stop.withLock { $0 = true }
                    await slot.analysis()?.remove()
                }
            }
        }
        let rendered = try await blockingRun(
            name: url.deletingPathExtension().lastPathComponent, kind: .clipRender,
            cancelled: .clipRender(.cancelled), yielded: .clipRenderYielded, ripple: false, agent: agent
        ) { session, lock, flags in
            let slot = await taking.withLock { $0.take() }?.value
            if let slot { flags.whenCancelled { slot.stop.withLock { $0 = true } } }
            // A running analysis job of the Preview ends here, so the render runs no second one.
            let analysis = await slot?.analysis()
            // The main actor got each value of the job before this hop, and the work reports its own.
            if slot != nil { await MainActor.run { [weak self] in self?.effectPreview.handOff = nil } }
            let done = await renderOffMain(
                clips, request: request, of: session, lock: lock, analysis: analysis, environment: environment,
                flags: flags,
                progress: { fraction in
                    Task { @MainActor [weak self] in
                        self?.importProgressed(flags, fraction)
                        progress(fraction)
                    }
                })
            await environment.clipRenderWorkDone()
            return done.map {
                (
                    $0.session,
                    (
                        clips: $0.clips, treatment: $0.treatment!, unchanged: $0.unchanged, repairs: $0.repairs,
                        analyses: $0.analyses, skipped: $0.skipped
                    ),
                    made: $0.made
                )
            }
        }
        return ClipRenderReport(
            clips: rendered.clips, treatment: rendered.treatment, unchanged: rendered.unchanged,
            repairs: rendered.repairs, analyses: rendered.analyses, skipped: rendered.skipped)
    }
}

/// `renderRequest` on a utility GCD thread, in the package that `lock` holds now, as `convertImport`
/// runs an import. It removes `analysis` at each end.
@concurrent nonisolated private func renderOffMain(
    _ clips: [ClipID], request: ClipRenderRequest, of session: Session, lock: PackageLock,
    analysis: DebleedAnalysis?, environment: CaptureEnvironment, flags: ImportFlags,
    progress: @escaping @Sendable (Double) -> Void
) async -> Result<ClipRenderOutcome, StudioError> {
    @Sendable func run() -> Result<ClipRenderOutcome, StudioError> {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let package: URL
        do throws(SessionFileError) { package = try lock.package() } catch {
            analysis?.remove()
            return .failure(.file(error))
        }
        do throws(ClipRenderError) {
            return .success(
                try renderRequest(
                    clips, request: request, of: session, in: package, freeBytes: { environment.freeBytes(lock) },
                    readFault: environment.clipRenderRead, analysis: analysis, progress: progress,
                    isCancelled: {
                        environment.importStep()
                        return flags.isCancelled
                    }))
        } catch {
            return .failure(.clipRender(error))
        }
    }
    return await onJobThread(qos: .utility, run)
}
