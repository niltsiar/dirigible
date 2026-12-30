// The two functions below shadow the ones of the standard library, so this module holds the one copy of each.
//
// With macOS 14 as the target, the compiler puts a copy of each into every module that calls it. A debug build
// optimizes only some modules (Package.swift), and the two sorts of copy have different frame sizes. The
// linker can keep the code of one with the frame size of the other. The test process then aborts with "freed
// pointer was not the last allocation". A file that calls one of them imports DirigibleCore, and
// scripts/check-async-frames.py finds a mix. Delete this file when the target is macOS 15.

package func withTaskCancellationHandler<T>(
    operation: () async throws -> T, onCancel handler: @Sendable () -> Void,
    isolation: isolated (any Actor)? = #isolation
) async rethrows -> T {
    try await _Concurrency.withTaskCancellationHandler(operation: operation, onCancel: handler, isolation: isolation)
}

package func withCheckedContinuation<T>(
    isolation: isolated (any Actor)? = #isolation, function: String = #function,
    _ body: (CheckedContinuation<T, Never>) -> Void
) async -> sending T {
    await _Concurrency.withCheckedContinuation(isolation: isolation, function: function, body)
}
