import CMainStack
import Foundation
import Testing
import os

/// Runs `body` on a new thread of `qos` and returns its result, or nil at the hang bound.
func onThread<T: Sendable>(_ qos: QualityOfService, _ body: @escaping @Sendable () -> T) async -> T? {
    let result = OSAllocatedUnfairLock<T?>(initialState: nil)
    let thread = Thread {
        let value = body()
        result.withLock { $0 = value }
    }
    thread.qualityOfService = qos
    thread.start()
    var wait = BoundedWait("onThread", "the thread ends")
    defer { wait.end() }
    while !wait.isPastBound {
        if let value = result.withLock({ $0 }) { return value }
        wait.report()
        try? await Task.sleep(for: .milliseconds(5))
    }
    wait.fail()
    return nil
}
