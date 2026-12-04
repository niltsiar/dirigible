import CoreAudio
import Foundation
import Testing

@testable import DirigibleAudio

/// The fake HAL and clock of an `IOBufferRequests`. Each device reads 512 frames and the range
/// 15...4096 until the test sets it. A write logs "<device> <frames>" and the label of its queue,
/// and stores the size when it succeeds. The sleep logs its deadline and returns at once, or waits
/// in the gate of `holdSleeps`. `events` has each write and each `note` of a fake HAL in one order.
final class BufferFake: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [AudioObjectID: (size: Int, range: ClosedRange<Int>)] = [:]
    private var failing: Set<String> = []
    private var writeLog: [String] = []
    private var eventLog: [String] = []
    private var queueLog: [String] = []
    private var offset = Duration.zero
    private var sleepLog: [ContinuousClock.Instant] = []
    private var sleepGate: AsyncGate?
    let t0 = ContinuousClock.now

    var writes: [String] { lock.withLock { writeLog } }
    var writeQueues: [String] { lock.withLock { queueLog } }
    var sleeps: [ContinuousClock.Instant] { lock.withLock { sleepLog } }
    var events: [String] { lock.withLock { eventLog } }

    func note(_ event: String) { lock.withLock { eventLog.append(event) } }

    /// The size that `device` reads now: what the last successful write stored.
    func size(_ device: AudioObjectID) -> Int { lock.withLock { devices[device]?.size ?? 512 } }

    func set(_ device: AudioObjectID, size: Int, range: ClosedRange<Int> = 15...4096) {
        lock.withLock { devices[device] = (size, range) }
    }

    /// Each later write "<device> <frames>" returns false and stores nothing.
    func fail(_ write: String) { lock.withLock { _ = failing.insert(write) } }

    /// Sets the clock to `t0 + offset`.
    func at(_ offset: Duration) { lock.withLock { self.offset = offset } }

    /// The first later sleep waits in `gate` after it logs its deadline.
    func holdSleeps(in gate: AsyncGate) { lock.withLock { sleepGate = gate } }

    func registry() -> IOBufferRequests {
        IOBufferRequests(
            read: { device in self.lock.withLock { self.devices[device] ?? (512, 15...4096) } },
            write: { device, frames in
                let label = String(cString: __dispatch_queue_get_label(nil))
                return self.lock.withLock {
                    let write = "\(device) \(frames)"
                    self.writeLog.append(write)
                    self.eventLog.append(write)
                    self.queueLog.append(label)
                    guard !self.failing.contains(write) else { return false }
                    self.devices[device] = (frames, self.devices[device]?.range ?? 15...4096)
                    return true
                }
            },
            now: { self.lock.withLock { self.t0 + self.offset } },
            sleep: { deadline in
                let gate = self.lock.withLock { () -> AsyncGate? in
                    self.sleepLog.append(deadline)
                    return self.sleepGate
                }
                await gate?.wait()
            })
    }
}

/// The per-process registry of IO buffer requests of the record monitor (decision 0044).
struct IOBufferRequestsTests {
    @Test func theTargetFollowsTheRateAndTheRange() throws {
        let rows: [(rate: Double, range: ClosedRange<Int>, current: Int, writes: [String])] = [
            (48_000, 15...4096, 512, ["7 128"]),
            (44_100, 15...4096, 512, ["7 118"]),
            (96_000, 15...4096, 512, ["7 256"]),
            (48_000, 256...4096, 512, ["7 256"]),
            (48_000, 15...4096, 128, []),
            (48_000, 15...4096, 64, []),
            (48_000, 15...4096, 129, ["7 128"]),
        ]
        for row in rows {
            let fake = BufferFake()
            fake.set(7, size: row.current, range: row.range)
            _ = fake.registry().request(7, rate: row.rate)
            #expect(fake.writes == row.writes, "rate \(row.rate), range \(row.range), current \(row.current)")
        }
    }

    @Test func theLastReleaseRestores() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let input = try #require(registry.request(7, rate: 48_000))
        let output = try #require(registry.request(7, rate: 48_000))
        #expect(fake.writes == ["7 128"])
        registry.release(input)
        #expect(fake.writes == ["7 128"])
        registry.release(output)
        #expect(fake.writes == ["7 128", "7 512"])
    }

    @Test func aSecondReleaseOfOneHoldDoesNothing() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let first = try #require(registry.request(7, rate: 48_000))
        let second = try #require(registry.request(7, rate: 48_000))
        registry.release(first)
        registry.release(first)
        #expect(fake.writes == ["7 128"])
        registry.release(second)
        #expect(fake.writes == ["7 128", "7 512"])
    }

    @Test func aRequestInATakeWritesNothing() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let before = try #require(registry.request(7, rate: 48_000))
        #expect(fake.writes == ["7 128"])
        registry.takeStarted()
        let other = registry.request(8, rate: 48_000)
        let joined = try #require(registry.request(7, rate: 48_000))
        #expect(fake.writes == ["7 128"])
        registry.release(before)
        registry.takeEnded()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128"])
        if let other { registry.release(other) }
        registry.release(joined)
        #expect(fake.writes == ["7 128", "7 512"])
    }

    @Test func aReleaseInATakeRestoresAfterIt() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let hold = try #require(registry.request(7, rate: 48_000))
        registry.takeStarted()
        registry.release(hold)
        #expect(fake.writes == ["7 128"])
        registry.takeEnded()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128", "7 512"])
        #expect(fake.writeQueues.last == registry.queue.label)
    }

    @Test func aRequestAfterADeferredReleaseJoins() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let first = try #require(registry.request(7, rate: 48_000))
        registry.takeStarted()
        registry.release(first)
        let second = try #require(registry.request(7, rate: 48_000))
        registry.takeEnded()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128"])
        registry.release(second)
        #expect(fake.writes == ["7 128", "7 512"])
    }

    @Test func aRestoreThatFindsANewTakeWaits() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        let hold = try #require(registry.request(7, rate: 48_000))
        registry.takeStarted()
        registry.release(hold)
        // The gate holds the registry queue, so the second take starts before the restore runs.
        let gate = Gate()
        defer { gate.open() }
        registry.queue.async { gate.waitOnce() }
        registry.takeEnded()
        registry.takeStarted()
        gate.open()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128"])
        registry.takeEnded()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128", "7 512"])
    }

    @Test func aFailedRestoreDropsTheEntry() throws {
        let fake = BufferFake()
        let registry = fake.registry()
        fake.fail("7 512")
        let hold = try #require(registry.request(7, rate: 48_000))
        registry.release(hold)
        #expect(fake.writes == ["7 128", "7 512"])
        fake.set(7, size: 512)
        _ = registry.request(7, rate: 48_000)
        #expect(fake.writes == ["7 128", "7 512", "7 128"])
    }

    @Test func theSettleWaitFollowsTheLastWrite() async throws {
        let fake = BufferFake()
        let registry = fake.registry()
        await registry.settle()
        #expect(fake.sleeps.isEmpty)
        _ = try #require(registry.request(7, rate: 48_000))
        fake.at(.milliseconds(100))
        await registry.settle()
        #expect(fake.sleeps == [fake.t0 + .seconds(1)])
        fake.at(.milliseconds(1100))
        await registry.settle()
        #expect(fake.sleeps == [fake.t0 + .seconds(1)])

        let failed = BufferFake()
        failed.fail("7 128")
        let failing = failed.registry()
        #expect(failing.request(7, rate: 48_000) == nil)
        #expect(failed.writes == ["7 128"])
        await failing.settle()
        #expect(failed.sleeps.isEmpty)
    }

    /// A cancelled take start (an MCP `record` call whose connection closed) still waits out the
    /// settle limit before its take writer starts.
    @Test func theLiveSleepWaitsInACancelledTask() async {
        let (cancelled, deadline, woke) = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            // Read after the task runs: a task that starts late under load must not pass a sleep that returns at once.
            let deadline = ContinuousClock.now + .milliseconds(500)
            await IOBufferRequests.sleepLive(until: deadline)
            return (Task.isCancelled, deadline, ContinuousClock.now)
        }.value
        #expect(cancelled, "the sleep ran in a cancelled task")
        #expect(woke >= deadline, "the sleep returned \(deadline - woke) before its deadline")
    }
}
