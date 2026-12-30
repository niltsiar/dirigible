import DirigibleCore
import Foundation

/// `body` on a GCD global queue at `qos`: a job body blocks on file I/O or the engine for seconds,
/// so it stays off the main thread and the cooperative pool. This is the bridge for a body with no
/// cancel flag.
func onJobThread<T: Sendable>(qos: DispatchQoS.QoSClass, _ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: qos).async {
            dispatchPrecondition(condition: .notOnQueue(.main))
            continuation.resume(returning: body())
        }
    }
}
