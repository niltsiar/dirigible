import DirigibleCore
import Foundation
import os

/// What a take gives a device writer for its second copy (decision 0082).
struct SecondCopySetup: Sendable {
    let files: TakeFiles
    /// The bound of the buffer in device frames, as seconds at the rate of each record.
    let bufferSeconds: Double
    /// The bound of the buffer in sample bytes.
    let bufferBytes: Int
    /// Tests only: runs on the copy queue before each job.
    let gate: (@Sendable () -> Void)?
    let report: @Sendable (SecondCopyReport) -> Void
    /// Runs on the copy queue after the copy segments end, before `finished` is true.
    let onEnd: @Sendable () -> Void
    /// Runs once, before the `finished` report: at `release()`, or after `onEnd`.
    var onRelease: @Sendable () -> Void = {}

    /// The report of the copy `TrackSegments`: its write errors and reopens.
    var segmentReport: @Sendable (Report) -> Void {
        { [report] in SecondCopyReport($0).map(report) }
    }
}

/// A fact of one second-copy writer for the studio.
enum SecondCopyReport: Sendable, Equatable {
    /// The copy of `arm` writes again: a reopen after a write error, or the first kept record
    /// after a drop.
    case recording(arm: Int)
    /// The copy segment of `arm` closed on a write error with its raw status.
    case writeFailed(arm: Int, status: Int32)
    /// The buffer was full, so the copy of `arm` dropped a record.
    case tooSlow(arm: Int)
    /// The copy queue ended the copy.
    case finished

    /// The copy fact of a report of the copy `TrackSegments`, else nil.
    init?(_ report: Report) {
        switch report {
        case .state(_, let arm, .writeFailed, let status): self = .writeFailed(arm: arm, status: status ?? 0)
        case .state(_, let arm, .recording, _): self = .recording(arm: arm)
        default: return nil
        }
    }
}

/// The second copy of one device writer: a `TrackSegments` on its own serial queue. The writer
/// queue sends it the calls that change the files of the tracks, and it never blocks the writer
/// queue: the calls wait in a bounded buffer, and one job of the copy queue writes all of them.
final class SecondCopyWriter: @unchecked Sendable {
    enum Call: Sendable {
        case write(InputRecord)
        case endSegment
        case use(InputDevice)
        case useChannels([Int])
    }

    private enum Job: Sendable {
        case call(Call)
        /// The end of the segments before the first kept record after a drop, with the arms that
        /// the drop stopped.
        case resume(Set<Int>)
        case finish
    }

    private struct Buffer {
        var jobs: [Job] = []
        /// The device frames and the sample bytes of the kept writes that the copy has not written.
        var frames = 0
        var bytes = 0
        var running = false
        /// True from a drop to the next kept write.
        var dropping = false
        /// The arms that the last drop stopped: the arms with no write fault at the drop.
        var slowed: Set<Int> = []
        /// The arms with a write fault at the end of the last copy job.
        var faulted: Set<Int> = []
        /// True from the first `finish`: a later call does nothing.
        var finishing = false
        var finished = false
        var released = false
    }

    private let setup: SecondCopySetup
    private let arms: [Int]
    private let queue: DispatchQueue
    /// Copy queue only.
    private var segments: TrackSegments
    private let buffer = OSAllocatedUnfairLock(initialState: Buffer())

    /// `segments` writes to `setup.files` and reports through `setup.segmentReport`.
    init(segments: TrackSegments, setup: SecondCopySetup) {
        self.segments = segments
        self.setup = setup
        arms = segments.arms
        queue = DispatchQueue(label: "Dirigible.SecondCopyWriter.\(arms.min() ?? 0)")
    }

    /// Any thread: true after the copy queue ran `finish`.
    var finished: Bool { buffer.withLock { $0.finished } }

    /// Any thread: the device frames of the kept writes that the copy has not written.
    var heldFrames: Int { buffer.withLock { $0.frames } }

    /// Writer queue only. A `.write` past `bufferSeconds` of device frames or `bufferBytes` of
    /// samples is dropped, and the first drop after a kept write reports `tooSlow` for each arm
    /// with no write fault. The next kept `.write` ends the copy segments first, and the copy queue
    /// then reports `recording` for each of those arms that has no write fault. The other calls
    /// are always kept and report nothing. A call after `finish` does nothing.
    func send(_ call: Call) {
        let bytes = if case .write(let record) = call { Self.bytes(of: record) } else { 0 }
        let (start, slowed) = buffer.withLock { buffer -> (Bool, Set<Int>) in
            guard !buffer.finishing else { return (false, []) }
            if case .write(let record) = call {
                guard Double(buffer.frames + record.frameCount) <= setup.bufferSeconds * record.nominalRate,
                    buffer.bytes + bytes <= setup.bufferBytes
                else {
                    guard !buffer.dropping else { return (false, []) }
                    buffer.dropping = true
                    buffer.slowed = Set(arms).subtracting(buffer.faulted)
                    return (false, buffer.slowed)
                }
                buffer.frames += record.frameCount
                buffer.bytes += bytes
                if buffer.dropping { buffer.jobs.append(.resume(buffer.slowed)) }
                buffer.dropping = false
            }
            buffer.jobs.append(.call(call))
            return (Self.claim(&buffer), [])
        }
        for arm in arms where slowed.contains(arm) { setup.report(.tooSlow(arm: arm)) }
        if start { queue.async { [self] in run() } }
    }

    /// The writer queue, or the stop for a device writer that never attached: after the calls in
    /// the buffer, the copy queue ends the segments, runs `onEnd` and `release()`, and sets
    /// `finished`. A second call does nothing.
    func finish() {
        let start = buffer.withLock { buffer in
            guard !buffer.finishing else { return false }
            buffer.finishing = true
            buffer.jobs.append(.finish)
            return Self.claim(&buffer)
        }
        if start { queue.async { [self] in run() } }
    }

    /// The stop for a device writer that misses the stop deadline: runs `onRelease` and reports
    /// `finished` now, so no wait counts the copy. The copy still takes the calls until its device
    /// writer finishes it. A second call, or a call after the end, does nothing.
    func release() {
        let first = buffer.withLock { buffer in
            defer { buffer.released = true }
            return !buffer.released
        }
        guard first else { return }
        setup.onRelease()
        setup.report(.finished)
    }

    private static func bytes(of record: InputRecord) -> Int {
        record.buffers.reduce(0) { $0 + $1.count } * MemoryLayout<Float>.size
    }

    /// True when no job runs: the caller starts one.
    private static func claim(_ buffer: inout Buffer) -> Bool {
        defer { buffer.running = true }
        return !buffer.running
    }

    /// The job: it takes all the calls of the buffer, writes them with one append for each file,
    /// and goes on until the buffer is empty.
    private func run() {
        while true {
            setup.gate?()
            let jobs = buffer.withLock { buffer in
                defer { buffer.jobs = [] }
                if buffer.jobs.isEmpty { buffer.running = false }
                return buffer.jobs
            }
            guard !jobs.isEmpty else { return }
            var frames = 0
            var bytes = 0
            for job in jobs {
                switch job {
                case .call(.write(let record)):
                    _ = segments.write(record)
                    frames += record.frameCount
                    bytes += Self.bytes(of: record)
                case .call(.endSegment): segments.endSegment()
                case .call(.use(let device)): segments.use(device)
                case .call(.useChannels(let channels)): _ = segments.use(channels: channels)
                case .resume(let slowed):
                    segments.endSegment()
                    let failed = segments.failedArms
                    for arm in arms where slowed.contains(arm) && !failed.contains(arm) {
                        setup.report(.recording(arm: arm))
                    }
                case .finish: end()
                }
            }
            segments.commit()
            // The copy reads no level: the call clears the loudness blocks that the meters keep.
            _ = segments.takeLevels()
            let failed = segments.failedArms
            buffer.withLock { [frames, bytes] buffer in
                buffer.frames -= frames
                buffer.bytes -= bytes
                buffer.faulted = failed
            }
        }
    }

    private func end() {
        segments.endSegment()
        setup.onEnd()
        release()
        buffer.withLock { $0.finished = true }
    }
}
