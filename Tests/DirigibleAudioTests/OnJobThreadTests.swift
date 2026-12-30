import Foundation
import Testing
import os

@testable import DirigibleAudio

/// `onJobThread(qos:)`, the bridge of a blocking job body: the body runs off the main thread and off
/// the cooperative pool, at the QoS of the call, and the call returns its value.
@MainActor struct OnJobThreadTests {
    /// What the body sees of its thread.
    struct Seen: Sendable {
        let isMainThread: Bool
        let queue: String
        let qos: qos_class_t

        static func now() -> Seen {
            Seen(
                isMainThread: Thread.isMainThread, queue: String(cString: __dispatch_queue_get_label(nil)),
                qos: qos_class_self())
        }
    }

    @Test func theCallReturnsTheValueOfTheBody() async {
        let value = await onJobThread(qos: .utility) { "job \(6 * 7)" }

        #expect(value == "job 42")
    }

    enum Bridge: CaseIterable { case onJobThread, utilityRead }

    /// An object that the work of a call holds, as a package lock.
    final class Held: Sendable {}

    /// A task on `InlineExecutor` goes on inside the `resume` of the bridge, while the dispatch block
    /// has not ended. The work waits until the task suspends, so the call never returns before that.
    @available(macOS 15, *) @Test(arguments: Bridge.allCases)
    func theWorkIsFreeWhenTheCallReturns(_ bridge: Bridge) async {
        let executor = InlineExecutor()
        defer { executor.suspended.open() }
        let isFree = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        Task(executorPreference: executor) {
            let free = await Self.workIsFree(after: bridge, suspended: executor.suspended)
            isFree.withLock { $0 = free }
        }
        await until("the call returns") { isFree.withLock { $0 } != nil }

        #expect(isFree.withLock { $0 } == true, "the dispatch block still holds the work")
    }

    nonisolated static func workIsFree(after bridge: Bridge, suspended: Gate) async -> Bool {
        weak var held: Held?
        do {
            let object = Held()
            held = object
            let work: @Sendable () -> Void = { withExtendedLifetime(object) { suspended.waitOnce() } }
            switch bridge {
            case .onJobThread: await onJobThread(qos: .utility, work)
            case .utilityRead: await utilityRead { _ in work() }
            }
        }
        return held == nil
    }
}

/// Runs each job before its `enqueue` returns, and opens `suspended` when the job suspends or ends.
@available(macOS 15, *)
private final class InlineExecutor: TaskExecutor {
    let suspended = Gate()

    func enqueue(_ job: consuming ExecutorJob) {
        job.runSynchronously(on: asUnownedTaskExecutor())
        suspended.open()
    }
}
