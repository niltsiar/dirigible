import CoreAudio
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The device list of decision 0015: one process listener and coalesced reads. Serialized: the
/// tests that make a private aggregate device wake the listener, so no other test of the suite
/// runs at that time. A test of another suite can still wake it: an engine start fires a
/// device-list call (probe P2 of run 2026-10-10-record-monitor-button).
@MainActor
@Suite(.serialized)
struct DeviceListListenerTests {
    /// A private aggregate device with no sub-device: this process sees it, and it needs no
    /// microphone and no prompt (probe Q3). Returns its object, or nil.
    nonisolated static func makeAggregate() -> AudioObjectID? {
        let description: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "dirigible.test.aggregate.\(getpid())",
            kAudioAggregateDeviceNameKey: "Dirigible test", kAudioAggregateDeviceIsPrivateKey: 1,
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        return AudioHardwareCreateAggregateDevice(description as CFDictionary, &id) == noErr ? id : nil
    }

    // MARK: Criterion 13, part

    /// The first read waits on a gate while 5 more calls come: one more read runs after it, and
    /// its list wins.
    @Test func aBurstGivesAtMostTwoReads() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let count = StepCounter()
        let lists: [[InputDevice]] = [[], [Self.mic]]
        let list = DeviceList {
            _ = count.next()
            await gate.wait()
            return lists[min(count.calls, 2) - 1]
        }
        await gate.entered()
        for _ in 0..<5 { list.changed() }
        gate.open()

        await until("the burst did not end") { list.reads == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(count.calls == 2)
        #expect(list.devices.map(\.uid) == ["mic"])
    }

    // MARK: Pool health

    /// As many reads as the concurrency pool is wide wait at the async read seam, and a pool hop
    /// still ends at once: an async wait holds no pool thread. The test proves the hold after it:
    /// every holder entered before the hop, and no holder ended before the hop.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func anAsyncSeamHoldsNoPoolThread() async {
        let count = ProcessInfo.processInfo.activeProcessorCount
        let entered = StepCounter()
        let ended = StepCounter()
        let release = OSAllocatedUnfairLock(initialState: false)
        defer { release.withLock { $0 = true } }
        for _ in 0..<count {
            _ = DeviceList {
                _ = entered.next()
                while !release.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
                _ = ended.next()
                return []
            }
        }
        await until("a holder did not enter") { entered.calls == count }
        let hop = ContinuousClock.now
        await Task.detached {}.value
        let (elapsed, endedAtHop) = (ContinuousClock.now - hop, ended.calls)
        release.withLock { $0 = true }
        await until("a hold did not end") { ended.calls == count }
        #expect(elapsed < .seconds(5), "the pool hop waited \(elapsed)")
        #expect(endedAtHop == 0, "a hold ended before the hop")
    }
}
