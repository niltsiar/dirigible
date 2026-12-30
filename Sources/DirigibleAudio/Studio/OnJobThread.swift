import DirigibleCore
import Foundation
import os

/// `body` on a GCD global queue at `qos`: a job body blocks on file I/O or the engine for seconds,
/// so it stays off the main thread and the cooperative pool. A body with a cancel flag reads it from
/// a lock of its caller. The body is free before the caller goes on, and so is a package lock in it.
func onJobThread<T: Sendable>(qos: DispatchQoS.QoSClass, _ body: @escaping @Sendable () -> T) async -> T {
    let work = OSAllocatedUnfairLock<(@Sendable () -> T)?>(initialState: body)
    return await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: qos).async {
            dispatchPrecondition(condition: .notOnQueue(.main))
            continuation.resume(returning: runAndFree(work))
        }
    }
}

/// Runs the body in `work`, and frees it before the return.
private func runAndFree<T: Sendable>(_ work: OSAllocatedUnfairLock<(@Sendable () -> T)?>) -> T {
    let body = work.withLock { body -> (@Sendable () -> T)? in
        defer { body = nil }
        return body
    }
    return body!()
}
