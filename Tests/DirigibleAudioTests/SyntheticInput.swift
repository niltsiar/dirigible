import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The sample and host times of a HAL call that are valid.
let validTimes: AudioTimeStampFlags = [.sampleTimeValid, .hostTimeValid]

/// Makes the `AudioBufferList` and the `AudioTimeStamp` of one IOProc call from `record`. The
/// channel count of buffer `i` is `buffers[i].count / frameCount`.
func withIOProcArguments<Result>(
    _ record: InputRecord, flags: AudioTimeStampFlags = validTimes,
    _ body: (UnsafePointer<AudioTimeStamp>, UnsafePointer<AudioBufferList>) -> Result
) -> Result {
    let list = AudioBufferList.allocate(maximumBuffers: record.buffers.count)
    var data: [UnsafeMutablePointer<Float>] = []
    defer {
        for pointer in data { pointer.deallocate() }
        free(list.unsafeMutablePointer)
    }
    for (index, samples) in record.buffers.enumerated() {
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: max(1, samples.count))
        pointer.initialize(from: samples, count: samples.count)
        data.append(pointer)
        list[index] = AudioBuffer(
            mNumberChannels: UInt32(samples.count / max(1, record.frameCount)),
            mDataByteSize: UInt32(samples.count * 4), mData: pointer)
    }
    var time = AudioTimeStamp()
    time.mSampleTime = record.sampleTime
    time.mHostTime = AudioConvertNanosToHostTime(record.hostTimeNanos)
    time.mRateScalar = 1
    time.mFlags = flags
    return body(&time, list.unsafePointer)
}

/// Calls `CaptureRing.ioProc` once, as the HAL does, after the rate listener effect.
func send(_ record: InputRecord, to ring: CaptureRing, flags: AudioTimeStampFlags = validTimes) {
    ring.setRate(record.nominalRate)
    withIOProcArguments(record, flags: flags) { time, list in
        var output = AudioBufferList()
        _ = CaptureRing.ioProc(1, time, list, time, &output, time, ring.context)
    }
}

/// The free bytes that the test environment gives. A test can change them during a take.
final class FreeBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64

    init(_ bytes: Int64 = 100_000_000_000) { self.bytes = bytes }

    var value: Int64 {
        get { lock.withLock { bytes } }
        set { lock.withLock { bytes = newValue } }
    }
}

extension CaptureEnvironment {
    /// The test HAL, `noWatchdog` as the watchdog limit (also for the first record), the
    /// microphone access `access` (nil: authorized), `free` bytes (default 100 GB), a disk
    /// check each 50 ms, the autosave step `saveSession` (default: the live write), a step
    /// before each finalize (default: none), and an offline Player. The copy wait of a stop ends when
    /// each copy writer ends or at the hang bound plus the stop limit; a real deadline sets `secondCopyNow`.
    static func test(
        _ hal: TestHAL, silenceLimit: Duration = noWatchdog, access: MicrophoneAccess? = nil,
        free: FreeBytes = FreeBytes(),
        saveSession: @escaping @Sendable (Session, PackageLock) async throws(SessionFileError) -> URL = live
            .saveSession,
        beforeFinalize: @escaping @Sendable () async -> Void = {}
    ) -> CaptureEnvironment {
        let bound = waitBound
        return CaptureEnvironment(
            hal: hal.hal, silenceLimit: silenceLimit, firstRecordLimit: silenceLimit, microphoneAccess: { access },
            freeBytes: { _ in free.value }, diskCheckInterval: .milliseconds(50), secondCopyNow: { .now - bound },
            saveSession: saveSession,
            listenOutput: .offline(), ioBuffers: .inert(), beforeFinalize: beforeFinalize, playerOutput: .offline,
            beforeLookUp: { _ in await hal.beforeLookUp() })
    }
}

/// A `Thread` that calls `CaptureRing.ioProc` with records, into the ring of the current input
/// of its device (`TestHAL.current`). It waits for an attach. Real-time pace sends one record each 10 ms; burst mode
/// sends as fast as the ring has room; `ignoreRoom` sends at once and lets a full ring drop.
final class SyntheticInput: @unchecked Sendable {
    enum Pace: Equatable {
        case realTime, burst, ignoreRoom
        /// Sends each record when the host clock is `nanos` past its host time: a device that
        /// delivers its frames late.
        case lagging(nanos: UInt64)
    }

    let hal: TestHAL
    let uid: String
    private let lock = NSLock()
    /// The threads that send now, and how many send into each input.
    private var sending = 0
    private var targets: [ObjectIdentifier: Int] = [:]
    private var started: Set<ObjectIdentifier> = []
    /// How many of those threads wait in their `hold` gate, for each input.
    private var held: [ObjectIdentifier: Int] = [:]
    /// The misses of the threads. A thread has no test, so `wait()` records them.
    private var misses: [String] = []

    init(_ hal: TestHAL, _ uid: String) {
        self.hal = hal
        self.uid = uid
        hal.register(self, for: uid)
    }

    private var isSending: Bool { lock.withLock { sending > 0 } }

    /// True once a producer of this feeder counted for `input`. It stays true after the producer ends.
    func hasStarted(into input: DeviceInput) -> Bool { lock.withLock { started.contains(ObjectIdentifier(input)) } }

    /// Sends `records` into `input`, or into the input of attach number `attach` of the device,
    /// or into the current input. It waits for that attach, and then for `delay`: a device that
    /// is slow to start its IO. With `package`, the host times of `records` count from
    /// `takeStart`: after the attach, they move to the take start that `package` saved, so a
    /// late start of the take does not cut them. A miss of the attach at the hang bound of the
    /// test that plays is an issue of the test that calls `wait()`.
    /// With `hold`, the thread waits in that gate after it counts for its input and before the
    /// first record: a producer that a stop cannot end.
    func play(
        _ records: [InputRecord], pace: Pace = .burst, flags: AudioTimeStampFlags = validTimes,
        into input: DeviceInput? = nil, attach: Int? = nil, delay: Duration = .zero, takeStartIn package: URL? = nil,
        hold: Gate? = nil
    ) {
        lock.withLock { sending += 1 }
        let attachWait = BoundedWait("SyntheticInput.attach", "SyntheticInput \(uid) did not attach")
        let thread = Thread { [self] in
            send(
                records, pace: pace, flags: flags, into: input, attach: attach, delay: delay, takeStartIn: package,
                hold: hold, attachWait: attachWait)
            lock.withLock { sending -= 1 }
        }
        // A real IOProc runs on a real-time thread; a busy suite must not starve this one.
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Waits until the records of each `play` are sent. It polls, so it does not hold the main
    /// actor. At the hang bound it records a failure. It records the attach misses of the threads
    /// in the test.
    func wait() async {
        var wait = BoundedWait("SyntheticInput.wait", "SyntheticInput \(uid) did not end")
        defer {
            wait.end()
            let found = lock.withLock { () -> [String] in
                defer { misses = [] }
                return misses
            }
            for text in found { Issue.record(Comment(rawValue: text)) }
        }
        while isSending {
            guard !wait.isPastBound else { return wait.fail() }
            wait.report()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Waits for the sends into `input` to stop. The test detach calls it after it marks `input`
    /// detached, so no thread writes into a ring after the writer frees it. False when each
    /// thread that still sends waits in its `hold` gate: a producer that a stop cannot end, so the
    /// test detach fails and the writer keeps the ring. A producer that does not end fails at the
    /// hang bound. It records no issue itself: it runs on the writer queue, so `wait()` records
    /// the miss in the test.
    func stop(_ input: DeviceInput) -> Bool {
        let id = ObjectIdentifier(input)
        var wait = BoundedWait("SyntheticInput.stop", "SyntheticInput \(uid) did not stop")
        defer { wait.end() }
        while true {
            let (sends, holds) = lock.withLock { (targets[id, default: 0], held[id, default: 0]) }
            if sends == 0 { return true }
            if holds == sends { return false }
            guard !wait.isPastBound else {
                miss("\(wait.message) (hang bound \(wait.bound))")
                return false
            }
            wait.report()
            usleep(1000)
        }
    }

    /// Calls `find` each 1 ms until it gives a value; nil at the hang bound of `wait`.
    static func poll<Value>(_ wait: inout BoundedWait, _ find: () -> Value?) -> Value? {
        defer { wait.end() }
        var found = find()
        while found == nil, !wait.isPastBound {
            wait.report()
            usleep(1000)
            found = find()
        }
        return found
    }

    /// Keeps the miss `text` for `wait()`, and writes it to stderr: a thread that no test waits
    /// for has no test to fail.
    private func miss(_ text: String) {
        lock.withLock { misses.append(text) }
        FileHandle.standardError.write(Data("\(text)\n".utf8))
    }

    private func send(
        _ records: [InputRecord], pace: Pace, flags: AudioTimeStampFlags, into target: DeviceInput?, attach: Int?,
        delay: Duration, takeStartIn package: URL?, hold: Gate?, attachWait: BoundedWait
    ) {
        var attachWait = attachWait
        let attached = Self.poll(&attachWait) { () -> DeviceInput? in
            if let target { return target }
            guard let attach else { return hal.current(uid) }
            let inputs = hal.inputs(uid)
            return inputs.count >= attach ? inputs[attach - 1] : nil
        }
        guard let input = attached else {
            miss("\(attachWait.message) (hang bound \(attachWait.bound))")
            return
        }
        var records = records
        if let package {
            guard let saved = (try? Session(contentsOf: package))?.recording?.takeStartHostTimeNanos else {
                miss("SyntheticInput \(uid) found no saved take start")
                return
            }
            // The operators wrap: a record can be before `takeStart`, and `saved` is less than
            // `takeStart` (1000 s) when the Mac booted less than 1000 s ago. The sum is in range.
            records = records.map {
                InputRecord(
                    sampleTime: $0.sampleTime, hostTimeNanos: $0.hostTimeNanos &- takeStart &+ saved,
                    frameCount: $0.frameCount, nominalRate: $0.nominalRate, buffers: $0.buffers)!
            }
        }
        if delay > .zero { usleep(UInt32(delay / .microseconds(1))) }
        // The check and the count are one step, so a stop either sees this thread or ends it.
        // The check reads the detached set of the HAL, so it covers each producer, also one
        // that a detach did not list.
        guard
            lock.withLock({ () -> Bool in
                guard !hal.isDetached(input) else { return false }
                targets[ObjectIdentifier(input), default: 0] += 1
                started.insert(ObjectIdentifier(input))
                return true
            })
        else { return }
        defer { lock.withLock { targets[ObjectIdentifier(input), default: 1] -= 1 } }
        if let hold {
            lock.withLock { held[ObjectIdentifier(input), default: 0] += 1 }
            hold.waitOnce()
            lock.withLock { held[ObjectIdentifier(input), default: 1] -= 1 }
        }
        let start = Date.now
        for (index, record) in records.enumerated() {
            if hal.isDetached(input) { return }
            if pace == .realTime {
                let delay = start.addingTimeInterval(Double(index) / 100).timeIntervalSinceNow
                if delay > 0 { usleep(UInt32(delay * 1e6)) }
            }
            if case .lagging(let lag) = pace {
                let (due, now) = (record.hostTimeNanos &+ lag, hostNanosNow())
                if due > now { usleep(UInt32((due - now) / 1000)) }
            }
            input.ring.setRate(record.nominalRate)
            let sent = withIOProcArguments(record, flags: flags) { time, list -> Bool in
                if pace != .ignoreRoom, !input.ring.hasRoom(for: list) {
                    let text = "SyntheticInput \(uid) found no ring room"
                    var room = BoundedWait("SyntheticInput.send", text, parent: attachWait)
                    defer { room.end() }
                    while !input.ring.hasRoom(for: list) {
                        if hal.isDetached(input) { return false }
                        guard !room.isPastBound else {
                            miss("\(text) (hang bound \(room.bound))")
                            return false
                        }
                        room.report()
                        usleep(500)
                    }
                }
                guard !hal.isDetached(input) else { return false }
                var output = AudioBufferList()
                _ = CaptureRing.ioProc(input.id, time, list, time, &output, time, input.ring.context)
                return true
            }
            if !sent { return }
        }
    }
}
