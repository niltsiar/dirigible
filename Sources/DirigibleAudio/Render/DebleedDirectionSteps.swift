import os

/// The frame count and the stop flag that the directions of one channel run share: `step` is the
/// step of each direction (`BleedCanceller.direction`). The lock guards only the count and the
/// flag, and the caller closures run outside it, because they can write to stdout or wait on stdin.
/// So when two threads run the directions, a slow `isCancelled` in one direction does not stop the
/// other. A cancel or a fault stops each direction within one block, also when one thread runs the
/// directions one after the other.
struct DebleedDirectionSteps: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (done: 0, stopped: false))
    private let progress: @Sendable (Int) -> Void
    private let isCancelled: @Sendable () -> Bool

    /// `progress` gets the frames of all directions done.
    init(progress: @escaping @Sendable (Int) -> Void, isCancelled: @escaping @Sendable () -> Bool) {
        (self.progress, self.isCancelled) = (progress, isCancelled)
    }

    /// True when a cancel or a fault stopped the run.
    var stopped: Bool { state.withLock { $0.stopped } }

    /// Adds `frames` to the frames done. False, with no caller closure, when the run stopped; else
    /// it calls `progress` and `isCancelled`, and false when `isCancelled` gives true.
    func step(_ frames: Int) -> Bool {
        let (done, stopped) = state.withLock { state in
            state.done += frames
            return (state.done, state.stopped)
        }
        guard !stopped else { return false }
        progress(done)
        guard !isCancelled() else {
            stop()
            return false
        }
        return true
    }

    func stop() { state.withLock { $0.stopped = true } }
}
