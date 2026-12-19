import DirigibleCore
import Foundation

/// What the effect preview of a studio does (decision 0054). `updating`: a window renders, and
/// the old loop, if any, plays on.
public enum EffectPreviewState: Hashable, Sendable { case stopped, updating, playing }

/// The effect preview of a studio: the engine, made at the first preview, the number of the last
/// call, and the state. `analysis` is the progress of the debleed analysis or of the run outputs
/// pass that the window waits for; each set of the state clears it. `debleed` is the analysis key of the last debleed window
/// that no render took, and `taking` the last take of an analysis by a render, which a close waits for.
struct EffectPreviewSlot {
    var engine: EffectPreview?
    var number = 0
    var state = EffectPreviewState.stopped {
        didSet { analysis = nil }
    }
    var analysis: DebleedProgress?
    var debleed: DebleedKey?
    var taking: Task<DebleedSlot?, Never>?
    /// Gets the fraction of the analysis job that a render took, until the job ends.
    var handOff: (@MainActor (Double) -> Void)?
}

extension Studio {
    public var effectPreviewState: EffectPreviewState { effectPreview.state }

    /// The step and the fraction of the debleed analysis or of the run outputs pass that an updating
    /// Preview waits for. Nil when neither reported progress since the last call, and when the
    /// Preview plays or stops.
    public var effectPreviewAnalysis: DebleedProgress? { effectPreview.analysis }

    /// Loops a 10 s window of `clip` rendered with `request`, as `listen` (decision 0054): from the
    /// playhead when it is inside the clip, else from the clip start. `clips` are the clips that
    /// the request renders, `clip` among them, so a de-clip measures the run of the render. A play
    /// stops first. A newer call wins: an older render ends and changes nothing, and the old loop
    /// plays until the new window is ready. Play, a take start, a blocking run, `settle()`, and a configuration change
    /// of the preview output stop it. It throws `.busy` when the studio is not idle, a render
    /// fault stops the preview and throws it, and a request with a de-ess throws `deessRefused`: the
    /// de-ess plays live (decision 0086). A debleed request resolves off the main actor first, and its
    /// windows share one analysis (decision 0087 D12), which `closeEffectPreview` removes. A debleed
    /// window holds an activity that keeps idle sleep away until its render ends. A debleed
    /// call takes its number before the resolve: a close or a newer call during the resolve wins with
    /// no throw of this call, and a refusal of the resolve stops the preview.
    public func startEffectPreview(_ request: ClipRenderRequest, of clip: ClipID, among clips: [ClipID], listen: Listen)
        async throws(StudioError)
    {
        try checkNotBusy()
        try checkReadable()
        guard !request.kinds.contains(.deess) else { throw .clipRender(.deessRefused) }
        let session = session
        var request = request
        if request.kinds.contains(.debleed) {
            effectPreview.number += 1
            let number = effectPreview.number
            // The resolve reads the take anchors in the package, so it runs off the main actor.
            let (lock, unresolved) = (lock, request)
            let resolved = await onJobThread(qos: .userInitiated) { () -> Result<ClipRenderRequest, StudioError> in
                do throws(StudioError) {
                    let package: URL
                    do throws(SessionFileError) { package = try lock.package() } catch { throw .file(error) }
                    do throws(ClipRenderError) {
                        return .success(try unresolved.resolved(clips, in: session, package: package))
                    } catch {
                        throw .clipRender(error)
                    }
                } catch {
                    return .failure(error)
                }
            }
            await environment.effectPreviewResolved()
            guard effectPreview.number == number else { return }
            do throws(StudioError) {
                request = try resolved.get()
                try checkNotBusy()
            } catch {
                stopEffectPreview()
                throw error
            }
        }
        let window: PreviewWindow
        do throws(SessionError) {
            window = try previewWindow(
                of: clip, among: clips, request: request, playhead: play.playhead, in: session)
        } catch {
            throw .clipRender(.session(error))
        }
        effectPreview.debleed = window.debleed?.key
        effectPreview.number += 1
        let number = effectPreview.number
        let engine = effectPreviewEngine()
        engine.supersede(number)
        effectPreview.state = .updating
        await stopPlay()
        let activity =
            window.debleed == nil
            ? nil
            : ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: environment.previewAnalysisReason)
        defer { if let activity { ProcessInfo.processInfo.endActivity(activity) } }
        do throws(StudioError) {
            guard try await engine.play(window, of: session, listen: listen, number: number) else { return }
        } catch {
            if effectPreview.number == number { effectPreview.state = .stopped }
            throw error
        }
        if effectPreview.number == number { effectPreview.state = .playing }
    }

    /// Stops the effect preview with no wait.
    public func stopEffectPreview() {
        guard effectPreview.state != .stopped, let engine = effectPreview.engine else { return }
        let number = takeEffectPreviewStop()
        Task { @concurrent in await engine.stop(number) }
    }

    /// Stops the effect preview and removes its debleed analysis, unless a render took it (decision
    /// 0087 D12): the close of a sheet, and the Cancel of the analysis of a Preview. It stops a
    /// running analysis job. It waits for the engine, for a take by a render that started
    /// before the close, for the end of the window render, for the end of the analysis job, and for
    /// the removal of its folder.
    /// `settle()` calls it.
    public func closeEffectPreview() async {
        effectPreview.debleed = nil
        let (number, taking) = (takeEffectPreviewStop(), effectPreview.taking)
        guard let engine = effectPreview.engine else { return }
        await engine.stop(number)
        _ = await taking?.value
        if effectPreview.taking == taking { effectPreview.taking = nil }
        await engine.removeAnalysis(number)
    }

    /// Stops the effect preview and its debleed analysis job with no wait, and the folder of the
    /// analysis goes: a take start. Capture comes first (decision 0019), and the app can make the
    /// analysis again.
    func endEffectPreviewForTake() {
        effectPreview.debleed = nil
        guard let engine = effectPreview.engine else { return }
        let number = takeEffectPreviewStop()
        Task { @concurrent in
            await engine.stop(number)
            await engine.removeAnalysis(number)
        }
    }

    /// Stops the effect preview and its debleed analysis job when the preview keeps an analysis or
    /// runs its job, and the folder of the analysis goes later: the disk check of a take in another
    /// studio (decision 0019). It waits for the stop flag of the job, not for the end of the job.
    /// True when an analysis was there.
    func endEffectPreviewAnalysis() async -> Bool {
        guard let engine = effectPreview.engine, await engine.debleed != nil else { return false }
        effectPreview.debleed = nil
        let number = takeEffectPreviewStop()
        await engine.stop(number)
        return await engine.endAnalysis(number)
    }

    /// Starts the take of the debleed analysis of the last debleed window, finished or with its job
    /// running, for a render of `request`. Call it before the first await of the render, so a close
    /// that comes later waits for the take. The task gives the slot when the render can use its
    /// analysis: the request has a debleed, and the key has no level under the debleed level, as
    /// each render key. Else it stops the job and removes the folder before it ends, so the render
    /// waits for no analysis and its space check never counts the folder. Nil when no window has a key.
    /// From the take of a usable slot, `progress` gets the fraction of the analysis of its job.
    func takeEffectPreviewAnalysis(
        for request: ClipRenderRequest, progress: @escaping @MainActor (Double) -> Void
    ) -> Task<DebleedSlot?, Never>? {
        guard let key = effectPreview.debleed, let engine = effectPreview.engine else { return nil }
        effectPreview.debleed = nil
        let usable = request.kinds.contains(.debleed) && key.below.isEmpty
        if usable { effectPreview.handOff = progress }
        let taking = Task { @concurrent () -> DebleedSlot? in
            guard let slot = await engine.takeAnalysis(key) else { return nil }
            guard usable else {
                await EffectPreview.discard(slot)
                return nil
            }
            return slot
        }
        effectPreview.taking = taking
        return taking
    }

    /// A new call number for a stop, which ends each older call, and `.stopped`.
    private func takeEffectPreviewStop() -> Int {
        effectPreview.number += 1
        effectPreview.engine?.supersede(effectPreview.number)
        effectPreview.state = .stopped
        return effectPreview.number
    }

    /// The engine of the preview. Its output is the output of the Player.
    private func effectPreviewEngine() -> EffectPreview {
        if let engine = effectPreview.engine { return engine }
        let engine = EffectPreview(
            package: { [lock] () throws(SessionFileError) in try lock.package() },
            output: environment.playerOutput, rate: session.sampleRate, start: environment.startEngine,
            readFault: environment.clipRenderRead, freeBytes: { [lock, environment] in environment.freeBytes(lock) },
            progress: { [weak self] value in Task { @MainActor in self?.effectPreviewAnalyzed(value) } },
            ended: { [weak self] number in
                guard let self else { return }
                Task { @MainActor in self.effectPreviewEnded(number) }
            })
        effectPreview.engine = engine
        return engine
    }

    /// A value of the debleed analysis job or of the run outputs pass: kept while a window updates,
    /// unless a later step or a larger fraction of the step came first, because the directions
    /// report from two threads. While a render waits for the job that it took, the render gets it.
    private func effectPreviewAnalyzed(_ value: DebleedProgress) {
        if let handOff = effectPreview.handOff {
            if value.step != .reduce { handOff(value.fraction) }
            return
        }
        let last = effectPreview.analysis.map { ($0.step, $0.fraction) } ?? (.lag, 0)
        guard effectPreview.state == .updating, (value.step, value.fraction) >= last else { return }
        effectPreview.analysis = value
        environment.effectPreviewAnalyzed(value)
    }

    /// A configuration change of the preview output stopped the loop of the call `number`. It
    /// takes the stop number as each other stop does, so a window render in flight starts no loop.
    private func effectPreviewEnded(_ number: Int) {
        guard effectPreview.number == number else { return }
        _ = takeEffectPreviewStop()
    }
}
