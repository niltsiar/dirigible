import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// A closure `DeviceHAL` with one device `duo` (2 channels, 48 kHz, object 7). It counts the
/// attaches and the clean detaches; "the device is free" is `attaches == cleanDetaches`. The app
/// test target cannot import `TestHAL` of `DirigibleAudioTests`.
final class CountingHAL: Sendable {
    private let counts = OSAllocatedUnfairLock(initialState: (attaches: 0, cleanDetaches: 0))
    private let inputs = OSAllocatedUnfairLock(initialState: [DeviceInput]())
    private let detachHold = OSAllocatedUnfairLock<DispatchSemaphore?>(initialState: nil)

    var attaches: Int { counts.withLock { $0.attaches } }
    var isFree: Bool { counts.withLock { $0.attaches == $0.cleanDetaches } }

    /// The live environment with this HAL, the access granted, no free-space limit, the offline
    /// outputs, IO buffer requests with no HAL call, and a watchdog limit of 60 s, so a device with
    /// no records is never lost in a test.
    var environment: CaptureEnvironment {
        let duo = InputDevice(
            uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
            latency: 0)!
        var environment = CaptureEnvironment.live
        environment.hal = DeviceHAL(
            lookUp: { $0 == duo.uid ? (7, duo) : nil },
            attach: { [counts, inputs, detachHold] input in
                counts.withLock { $0.attaches += 1 }
                inputs.withLock { $0.append(input) }
                return {
                    detachHold.withLock { $0 }?.wait()
                    counts.withLock { $0.cleanDetaches += 1 }
                    return true
                }
            }, watchDevices: { _ in { true } },
            attachListen: { _ in (512, 48_000, { true }) })
        environment.microphoneAccess = { nil }
        environment.freeBytes = { _ in .max }
        environment.listenOutput = .offline()
        environment.ioBuffers = .inert()
        environment.playerOutput = .offline
        environment.silenceLimit = noWatchdog
        environment.firstRecordLimit = noWatchdog
        return environment
    }

    /// The next detaches wait until `releaseDetach`, with no limit: a writer whose queue does not
    /// answer the stop. The test releases them in a `defer`.
    func holdDetach() { detachHold.withLock { $0 = DispatchSemaphore(value: 0) } }

    func releaseDetach() {
        let hold = detachHold.withLock { held in
            defer { held = nil }
            return held
        }
        for _ in 0..<8 { hold?.signal() }
    }

    /// Pushes `seconds` of stereo silence into the ring of the last attached input, as the IOProc
    /// does: records of 10 ms from now. The device writer drains them into the take. The writer
    /// attaches on its queue after the transport change, so it first waits (60 s limit) until an
    /// input is attached and not detached.
    @MainActor func feed(seconds: Double) async {
        await until("no input is attached") { !isFree }
        guard let input = inputs.withLock({ $0.last }) else {
            Issue.record("No input is attached")
            return
        }
        input.ring.setRate(48_000)
        let start = AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())
        for n in 0..<Int(seconds * 100) {
            var time = AudioTimeStamp()
            time.mSampleTime = Double(n * 480)
            time.mHostTime = AudioConvertNanosToHostTime(start + UInt64(n) * 10_000_000)
            time.mRateScalar = 1
            time.mFlags = [.sampleTimeValid, .hostTimeValid]
            var samples = [Float](repeating: 0, count: 960)
            samples.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                var output = AudioBufferList()
                withUnsafePointer(to: time) { time in
                    _ = CaptureRing.ioProc(7, time, &list, time, &output, time, input.ring.context)
                }
            }
        }
    }

    /// Calls the IOProc of the last attached input on a thread of its own at the pace of the
    /// clock, with stereo records of `frames` frames at 48 kHz, as a device with that buffer
    /// size does, until `stop` is true. Returns the record count at the stop.
    func stream(frames: Int, until stop: OSAllocatedUnfairLock<Bool>) async -> Int {
        guard let input = inputs.withLock({ $0.last }) else {
            Issue.record("No input is attached")
            return 0
        }
        input.ring.setRate(48_000)
        return await withCheckedContinuation { done in
            Thread.detachNewThread {
                let start = AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())
                var samples = [Float](repeating: 0.1, count: 2 * frames)
                var count = 0
                while !stop.withLock({ $0 }) {
                    let now = AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())
                    while UInt64(count * frames) * 1_000_000_000 / 48_000 <= now - start {
                        var time = AudioTimeStamp()
                        time.mSampleTime = Double(count * frames)
                        time.mHostTime = AudioConvertNanosToHostTime(
                            start + UInt64(count * frames) * 1_000_000_000 / 48_000)
                        time.mRateScalar = 1
                        time.mFlags = [.sampleTimeValid, .hostTimeValid]
                        samples.withUnsafeMutableBytes { bytes in
                            var list = AudioBufferList(
                                mNumberBuffers: 1,
                                mBuffers: AudioBuffer(
                                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                            var output = AudioBufferList()
                            withUnsafePointer(to: time) { time in
                                _ = CaptureRing.ioProc(7, time, &list, time, &output, time, input.ring.context)
                            }
                        }
                        count += 1
                    }
                    Thread.sleep(forTimeInterval: 0.001)
                }
                done.resume(returning: count)
            }
        }
    }
}

/// Counts the package writes of a studio. Each write still goes to the disk.
final class SaveCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    var writes: Int { count.withLock { $0 } }

    @MainActor init(_ studio: Studio) {
        let save = studio.environment.saveSession
        studio.environment.saveSession = { [count] session, lock throws(SessionFileError) in
            count.withLock { $0 += 1 }
            return try await save(session, lock)
        }
    }
}

/// Holds the first caller of `waitOnce` until `open`, with no limit: the test opens it in a
/// `defer`. Later callers pass. It blocks the thread of the caller, as the hold of a product step
/// on a GCD thread does. A copy of the `Gate` of `DirigibleAudioTests`: the test targets share no
/// code.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var used = false

    @available(*, noasync, message: "It blocks a thread of the concurrency pool. Use AsyncGate in async code.")
    func waitOnce() {
        guard
            lock.withLock({ () -> Bool in
                defer { used = true }
                return !used
            })
        else { return }
        // `noasync` refuses this call in async code, but not in a synchronous hook that a
        // `@concurrent` function calls. The label of the current queue names the pool, so such a
        // call is an issue, and it returns at once.
        guard !String(cString: __dispatch_queue_get_label(nil)).hasSuffix(".cooperative") else {
            Issue.record("Gate.waitOnce blocks a thread of the concurrency pool")
            return
        }
        semaphore.wait()
    }

    func open() { semaphore.signal() }
}

/// Holds the first caller of `wait` until `open`, with no limit: the test opens it in a `defer`.
/// It polls, so it blocks no thread of the concurrency pool. Later callers pass. A copy of the
/// gate of `DirigibleAudioTests`: the test targets share no code.
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    private var inside = false
    private var opened = false

    func wait() async {
        guard
            lock.withLock({ () -> Bool in
                defer { used = true }
                if !used { inside = true }
                return !used
            })
        else { return }
        let start = ContinuousClock.now
        defer { reportWait("AsyncGate.wait", since: start, "AsyncGate") }
        while !lock.withLock({ opened }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func open() { lock.withLock { opened = true } }

    /// Returns when the first caller is inside `wait`. At the hang bound, it records a failure.
    func entered() async {
        var wait = BoundedWait("AsyncGate.entered", "No block entered the gate")
        defer { wait.end() }
        while !lock.withLock({ inside }) {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Holds each caller of `wait` until `open`, with no limit: the test opens it in a `defer`. Once
/// open, every caller, now or later, passes. A caller suspends on a continuation, so the gate
/// has no poll and no wall-clock wait, and blocks no thread.
final class EventGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            let pass = lock.withLock { () -> Bool in
                if !opened { waiters.append(continuation) }
                return opened
            }
            if pass { continuation.resume() }
        }
    }

    func open() {
        let released = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            opened = true
            defer { waiters = [] }
            return waiters
        }
        for waiter in released { waiter.resume() }
    }
}
