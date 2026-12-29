import DirigibleCore
import Foundation

/// The end of a writer: its finish on the queue, and the give-up of a writer that never attached.
extension DeviceWriter {
    /// Waits for the tail, detaches, writes the rest of the ring, closes every segment, and ends the
    /// timer. Returns the gaps of the take. Each call returns the same gaps.
    @discardableResult
    func finish() async -> [Int: TakeResult.Gap] {
        await withCheckedContinuation { (done: CheckedContinuation<[Int: TakeResult.Gap], Never>) in
            queue.async { [self] in
                beginFinish()
                if phase == .ending { finishWaiters.append(done) } else { done.resume(returning: tracks.gaps) }
            }
        }
    }

    /// The steps of `finish` with no wait: the queue runs them after a blocked attach returns.
    func finishLater() { queue.async { [self] in beginFinish() } }

    /// The stop gives up a writer that never attached (decision 0030): a late attach tears down
    /// and writes nothing. False when an attach came first.
    func abandon() -> Bool { lifecycle.abandon() }

    /// The start state: not attached, attached, or abandoned. Any thread reads it.
    var startState: WriterLifecycle.Start { lifecycle.state }

    /// Runs `finishSteps()` now, or after the tail when frames of the take are in flight. The drain
    /// timer ends the tail and does not keep the writer, so the caller keeps it until the finish.
    private func beginFinish() {
        guard phase != .ending else { return }
        guard phase == .running, let limit = limitOfTail() else { return finishSteps() }
        tailLimit = limit
        phase = .ending
    }

    /// The host time that ends the tail. Nil when no frame of the take is in flight, or when that
    /// time is past: the stop of a timed take waited already.
    private func limitOfTail() -> UInt64? {
        let end = lifecycle.endHostNanos
        guard end < .max else { return nil }
        drain()
        guard let lastRecord, !hasLastFrame else { return nil }
        let (sum, overflow) = end.addingReportingOverflow(inputTail(inputLatency(atRate: lastRecord.rate)))
        let limit = overflow ? .max : sum
        return limit > hostNanosNow() ? limit : nil
    }

    /// True when the last record reaches the sound of the end.
    var hasLastFrame: Bool { lastRecord.map { $0.endNanos >= endStamp(atRate: $0.rate) } ?? false }

    /// True when the record starts before the sound of the end. In a take that ends before its start
    /// point T, the record also ends one record length before the sound of T, or the segment could
    /// cross T and give a clip there (decision 0070, Stop).
    func isInTake(_ record: InputRecord, length: UInt64) -> Bool {
        guard record.hostTimeNanos < endStamp(atRate: record.nominalRate) else { return false }
        guard let start = lateStartBase, lifecycle.endHostNanos < start else { return true }
        return record.hostTimeNanos + 2 * length <= start + inputLatency(atRate: record.nominalRate)
    }

    /// A device event in the tail: only the loss of the attached input ends the tail. It is no loss
    /// of the take, so it gives no gap and no new attach. An app has no device-list entry, and the
    /// loss of its aggregate comes as `.alive(false)`.
    func handleInTail(_ event: Event) {
        switch event {
        case .alive(false): finishSteps()
        case .devicesChanged:
            if app == nil, hal.lookUp(tracks.device.uid)?.id != input?.input.id { finishSteps() }
        case .rate, .layout, .alive(true): break
        }
    }

    /// The second copy ends on its own queue: the finish does not wait for it.
    func finishSteps() {
        guard phase != .finished else { return }
        // Before the detach, which can take seconds. Its drain can still give the first record.
        let wasSilent = app == nil && input != nil && now().awake - lastValid >= silenceLimit
        detach()
        gaveNoRecord = wasSilent && lastRecord == nil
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
        for waiter in finishWaiters { waiter.resume(returning: gaps) }
        finishWaiters = []
    }
}
