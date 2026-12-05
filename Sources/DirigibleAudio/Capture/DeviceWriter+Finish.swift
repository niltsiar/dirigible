import DirigibleCore
import Foundation

/// The end of a writer: its finish on the queue, and the give-up of a writer that never attached.
extension DeviceWriter {
    /// Detaches, writes the rest of the ring, closes every segment, and ends the timer. Returns
    /// the gaps of the take. A second call returns the same gaps.
    @discardableResult
    func finish() async -> [Int: TakeResult.Gap] {
        await withCheckedContinuation { (done: CheckedContinuation<[Int: TakeResult.Gap], Never>) in
            queue.async { [self] in
                finishSteps()
                done.resume(returning: tracks.gaps)
            }
        }
    }

    /// The steps of `finish` with no wait: the queue runs them after a blocked attach returns.
    func finishLater() { queue.async { [self] in finishSteps() } }

    /// The stop gives up a writer that never attached (decision 0030): a late attach tears down
    /// and writes nothing. False when an attach came first.
    func abandon() -> Bool { lifecycle.abandon() }

    /// The start state: not attached, attached, or abandoned. Any thread reads it.
    var startState: WriterLifecycle.Start { lifecycle.state }

    /// The second copy ends on its own queue: the finish does not wait for it.
    private func finishSteps() {
        guard phase != .finished else { return }
        detach()
        noteLimitedLines(at: .now, force: true)
        endSegments()
        copy?.finish()
        _ = unwatch?()
        spare?.deallocate()
        spare = nil
        timer?.cancel()
        phase = .finished
        let gaps = tracks.gaps
        // The clock read is in the lock section, so a reader that finds no record gets a later time.
        finishLock.withLock { $0.record = FinishRecord(gaps: gaps, at: .now) }
    }
}
