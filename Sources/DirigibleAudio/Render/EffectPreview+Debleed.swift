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
}

extension EffectPreview {
    /// The analysis of `source`: one job for each key, stored before the first await, so a later
    /// call of the same key awaits that job. A call that a newer call supersedes, also one at
    /// another Strength, does not stop the job. A call of another key stops the job of the old key
    /// and removes its folder.
    func analysis(_ source: DebleedSource, in package: URL) async -> Result<DebleedAnalysis, ClipRenderError> {
        if let slot = debleed, slot.key == source.key {
            if let ready = slot.ready { return .success(ready) }
            return await finished(slot.job, key: source.key)
        }
        let stop = OSAllocatedUnfairLock(initialState: false)
        let job = Task { await analyzeOffActor(source, in: package, stop: stop) }
        let old = debleed
        debleed = DebleedSlot(key: source.key, job: job, stop: stop)
        analyses += 1
        if let old { Self.discard(old) }
        return await finished(job, key: source.key)
    }

    private func finished(
        _ job: Task<Result<DebleedAnalysis, ClipRenderError>, Never>, key: DebleedKey
    ) async -> Result<DebleedAnalysis, ClipRenderError> {
        let result = await job.value
        if case .success(let analysis) = result, debleed?.key == key { debleed?.ready = analysis }
        return result
    }

    /// Keeps `outputs` as the run outputs of the Strength of `source`, and removes the WAVs of the
    /// Strength before, when the slot still has the key of `source`.
    func keep(_ outputs: [FileID: DebleedOutput], _ source: DebleedSource) {
        guard debleed?.key == source.key else { return }
        let old = debleed?.outputs?.files.values.map(\.url) ?? []
        debleed?.outputs = (source.debleed.decibels, outputs)
        for url in Set(old).subtracting(outputs.values.map(\.url)) { unlink(url.path) }
    }

    /// The finished analysis of `key`, which the caller now owns: the preview keeps no analysis.
    /// Nil when the preview has no finished analysis of that key.
    func takeAnalysis(_ key: DebleedKey) -> DebleedAnalysis? {
        guard let slot = debleed, slot.key == key, let ready = slot.ready else { return nil }
        debleed = nil
        return ready
    }

    /// Stops the job of `slot` and removes the folder of its analysis when the job ends.
    private static func discard(_ slot: DebleedSlot) {
        slot.stop.withLock { $0 = true }
        let job = slot.job
        Task { @concurrent in
            if case .success(let analysis) = await job.value { analysis.remove() }
        }
    }
}

/// `debleedAnalysis` of `source` on a user-initiated GCD thread, in a new scratch folder of
/// `package`, which goes when the analysis throws. It ends at the next block when `stop` is set.
@concurrent nonisolated private func analyzeOffActor(
    _ source: DebleedSource, in package: URL, stop: OSAllocatedUnfairLock<Bool>
) async -> Result<DebleedAnalysis, ClipRenderError> {
    await onJobThread(qos: .userInitiated) {
        Result { () throws(ClipRenderError) in
            let folder = try makeDebleedScratch(in: package)
            do throws(ClipRenderError) {
                return try debleedAnalysis(
                    source.key.clips.map(\.id), source.debleed, of: source.session, in: package, scratch: folder,
                    progress: { _ in }, isCancelled: { stop.withLock { $0 } })
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }
}
