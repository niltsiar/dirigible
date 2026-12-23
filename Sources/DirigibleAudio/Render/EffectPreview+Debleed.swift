import DirigibleCore
import Foundation
import os

/// The debleed analysis of one key that the preview keeps (decision 0087 choice 3): the job, the
/// stop flag of the job, the analysis when the job is done, and the run outputs of the last
/// Strength that a window made.
struct DebleedSlot {
    let key: DebleedKey
    let job: Task<Result<DebleedAnalysis, ClipRenderError>, Never>
    let stop: OSAllocatedUnfairLock<Bool>
    var ready: DebleedAnalysis?
    var outputs: (decibels: Int, files: [FileID: DebleedOutput])?

    /// The analysis of the slot: at once when it is ready, else at the end of the job. Nil when the
    /// job failed or stopped.
    func analysis() async -> DebleedAnalysis? {
        if let ready { return ready }
        if case .success(let analysis) = await job.value { return analysis }
        return nil
    }
}

extension EffectPreview {
    /// The analysis of `source`: one job for each key, stored before the first await, so a later
    /// call of the same key awaits that job. A call that a newer call superseded, also one at
    /// another Strength, does not stop the job. A call of another key stops the job of the old key,
    /// and the new job starts when the window render has ended and the old folder is gone. A job
    /// that fails empties the slot, so the next call of the key runs a new job. The job first checks
    /// that its files are on this Mac, and refuses with `notDownloaded`. Then it checks the space for
    /// the scratch of the render (`debleedScratchBytes`), and refuses with `space`.
    func analysis(_ source: DebleedSource, in package: URL) async -> Result<DebleedAnalysis, ClipRenderError> {
        if let slot = debleed, slot.key == source.key {
            if let ready = slot.ready { return .success(ready) }
            return await finished(slot.job)
        }
        let stop = OSAllocatedUnfairLock(initialState: false)
        let (old, rendering) = (debleed, rendering)
        let job = Task { [freeBytes, isDownloaded, progress] in
            if let old {
                _ = await rendering?.value
                await Self.discard(old)
            }
            return await analyzeOffActor(
                source, in: package, freeBytes: freeBytes, isDownloaded: isDownloaded, stop: stop, progress: progress)
        }
        debleed = DebleedSlot(key: source.key, job: job, stop: stop)
        analyses += 1
        return await finished(job)
    }

    private func finished(
        _ job: Task<Result<DebleedAnalysis, ClipRenderError>, Never>
    ) async -> Result<DebleedAnalysis, ClipRenderError> {
        let result = await job.value
        guard debleed?.job == job else { return result }
        switch result {
        case .success(let analysis): debleed?.ready = analysis
        case .failure: debleed = nil
        }
        return result
    }

    /// The run outputs that the window of `source` reads: those that the slot keeps at the Strength
    /// of `source`, or outputs to make from `analysis`. Before a make, the run outputs of another
    /// Strength go, so the folder holds the scratch of `debleedScratchBytes` at most.
    func debleedWindow(_ analysis: DebleedAnalysis, _ source: DebleedSource) -> DebleedWindow {
        if debleed?.key == source.key, let made = debleed?.outputs {
            if made.decibels == source.debleed.decibels { return .made(made.files) }
            debleed?.outputs = nil
            for url in Set(made.files.values.map(\.url)) { unlink(url.path) }
        }
        return .make(analysis, decibels: source.debleed.decibels)
    }

    /// Keeps `outputs`, which the call `number` made from `analysis`, as the run outputs of the
    /// Strength of `source`, and removes the WAVs of the Strength before. When a newer call came
    /// first, or the slot holds another analysis, it removes `outputs`: a close can have removed
    /// their folder, and a new slot of the same key has another folder.
    func keep(_ outputs: [FileID: DebleedOutput], _ source: DebleedSource, number: Int, analysis: DebleedAnalysis) {
        guard isNewest(number), debleed?.key == source.key, debleed?.ready?.folder == analysis.folder else {
            for url in Set(outputs.values.map(\.url)) { unlink(url.path) }
            return
        }
        let old = debleed?.outputs?.files.values.map(\.url) ?? []
        debleed?.outputs = (source.debleed.decibels, outputs)
        for url in Set(old).subtracting(outputs.values.map(\.url)) { unlink(url.path) }
    }

    /// The analysis of the preview, finished or with its job still running, which the caller now owns
    /// with the stop flag of the job: the preview keeps no analysis. It returns when the window render
    /// has ended, so no window writes in the folder after. Nil when the preview has no analysis.
    func takeAnalysis() async -> DebleedSlot? {
        guard let slot = debleed else { return nil }
        debleed = nil
        _ = await rendering?.value
        return slot
    }

    /// Stops the analysis job and removes the folder of the analysis, and returns when the window
    /// render and the job have ended and the folder is gone: a sheet close. When a call newer than
    /// `number` came first, it changes nothing, because the window of that call can read the analysis.
    func removeAnalysis(_ number: Int) async {
        guard isNewest(number) else { return }
        let slot = debleed
        debleed = nil
        _ = await rendering?.value
        if let slot { await Self.discard(slot) }
    }

    /// Stops the analysis job at once and removes the folder of the analysis later, when the window
    /// render and the job have ended: the disk check of a take, which must not wait for a job that
    /// stalls in a read. True when the preview kept an analysis or ran its job. When a call newer
    /// than `number` came first, it changes nothing.
    func endAnalysis(_ number: Int) -> Bool {
        guard isNewest(number), let slot = debleed else { return false }
        debleed = nil
        slot.stop.withLock { $0 = true }
        let rendering = rendering
        Task { @concurrent in
            _ = await rendering?.value
            await Self.discard(slot)
        }
        return true
    }

    /// Stops the job of `slot`, and removes the folder of its analysis when the job ends.
    @concurrent static func discard(_ slot: DebleedSlot) async {
        slot.stop.withLock { $0 = true }
        if case .success(let analysis) = await slot.job.value { analysis.remove() }
    }
}

/// A report to `progress` of a step and a fraction: a value when the step changes, when the fraction
/// grows by 0.005 or more, and 1 at the end, until `isStopped`. A nil step keeps the step of the
/// last value, and a nil fraction its fraction.
func debleedReporter(
    isStopped: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (DebleedProgress) -> Void
) -> @Sendable (DebleedStep?, Double?) -> Void {
    let sent = OSAllocatedUnfairLock<DebleedProgress?>(initialState: nil)
    return { step, fraction in
        guard !isStopped() else { return }
        let value = sent.withLock { last -> DebleedProgress? in
            let next = DebleedProgress(
                step: step ?? last?.step ?? .lag, fraction: min(1, fraction ?? last?.fraction ?? 0))
            if let last, next.step == last.step,
                next.fraction < last.fraction + 0.005 && (next.fraction < 1 || last.fraction == 1)
            {
                return nil
            }
            last = next
            return next
        }
        if let value { progress(value) }
    }
}

/// `debleedAnalysis` of `source` on a user-initiated GCD thread, in a new scratch folder of
/// `package`, which goes when the analysis throws. The entries of `source.key.below` render first,
/// as `renderLevels` renders them, into `Clips/` of the scratch folder, and the analysis reads
/// their files; their WAVs count in the space check. `checkDownloaded` runs before that check. It
/// ends at the next block when `stop` is set. `progress` gets the values of `debleedReporter` until
/// `stop` is set. The directions report from two threads, so a value can come after a larger one.
@concurrent nonisolated private func analyzeOffActor(
    _ source: DebleedSource, in package: URL, freeBytes: @escaping @Sendable () -> Int64,
    isDownloaded: @escaping @Sendable (URL) -> Bool, stop: OSAllocatedUnfairLock<Bool>,
    progress: @escaping @Sendable (DebleedProgress) -> Void
) async -> Result<DebleedAnalysis, ClipRenderError> {
    let report = debleedReporter(isStopped: { stop.withLock { $0 } }, progress: progress)
    return await onJobThread(qos: .userInitiated) {
        Result { () throws(ClipRenderError) in
            let (clips, below) = (source.key.clips.map(\.id), source.key.below)
            try DebleedReference.checkDownloaded(
                clips, source.debleed, of: source.session, in: package, isDownloaded: isDownloaded)
            var bytes = debleedScratchBytes(clips, in: source.session, below: Set(below.flatMap(\.clips)))
            for entry in below { bytes += try runSize(entry.clips, in: source.session).bytes }
            if let short = spaceShortfall(bytes: bytes, freeBytes: freeBytes) {
                throw .space(needed: short.needed, free: short.free)
            }
            let folder = try makeDebleedScratch(in: package)
            do throws(ClipRenderError) {
                var session = source.session
                for entry in below {
                    session = try renderClips(
                        [(entry.clips, entry.request.treatment)], of: session, in: package, output: folder, bytes: 0,
                        freeBytes: freeBytes, isDownloaded: isDownloaded, isCancelled: { stop.withLock { $0 } }
                    ).session
                }
                var analysis = try debleedAnalysis(
                    clips, source.debleed, of: session, in: package, scratch: folder,
                    output: below.isEmpty ? nil : folder, progress: { report(nil, $0) }, stepped: { report($0, nil) },
                    isCancelled: { stop.withLock { $0 } })
                if !below.isEmpty { analysis.rendered = session }
                report(nil, 1)
                return analysis
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }
}
