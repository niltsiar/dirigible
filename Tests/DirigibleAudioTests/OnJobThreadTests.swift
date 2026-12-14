import Foundation
import Testing

@testable import DirigibleAudio

/// `onJobThread(qos:)`, the bridge of a blocking job body with no cancel flag: the body runs off the
/// main thread and off the cooperative pool, at the QoS of the call, and the call returns its value.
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

    @Test func theBodyRunsOffTheMainThreadAndOffTheCooperativePool() async {
        let seen = await onJobThread(qos: .utility) { Seen.now() }

        #expect(!seen.isMainThread)
        #expect(!seen.queue.hasSuffix(".cooperative"), "the body runs on the pool queue \(seen.queue)")
    }

    @Test(arguments: [
        (DispatchQoS.QoSClass.utility, QOS_CLASS_UTILITY), (.userInitiated, QOS_CLASS_USER_INITIATED),
    ])
    func theBodyRunsAtTheQoSOfTheCall(_ qos: DispatchQoS.QoSClass, _ expected: qos_class_t) async {
        let seen = await onJobThread(qos: qos) { Seen.now() }

        #expect(seen.qos == expected, "QoS \(seen.qos.rawValue), expected \(expected.rawValue)")
    }

    @Test func theCallReturnsTheValueOfTheBody() async {
        let value = await onJobThread(qos: .utility) { "job \(6 * 7)" }

        #expect(value == "job 42")
    }
}
