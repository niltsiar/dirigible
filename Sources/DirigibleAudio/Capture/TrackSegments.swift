import DirigibleCore
import Foundation

/// The segment files of the tracks of one device for a take (decisions 0004, 0012, and 0013).
/// It splits each record into the channels of each track and writes one segment per track: a
/// checkpoint at the first record, at the first record at or after each further second of device
/// frames, and at the last record, and a flush every 5 s of device frames. It holds the frames of
/// each track and writes them with one append for each file: before each checkpoint, flush, and
/// silence fill, at the segment end, and at the end of each drain (`commit`). A clock event closes
/// the segments of every track, and the next record opens new ones. A write error closes the
/// segment of one track, and that track opens its next segment number 1 s of device frames after
/// the end of the append that failed.
/// With no take files, it is a monitor (decision 0015): it computes the peaks and opens no
/// segment. Its `DeviceWriter` uses it on the writer queue only.
struct TrackSegments {
    /// A gap of more than 1 ms before a new segment is a hole. The jitter of a host time is
    /// 200 µs or less (`Segment`), and a hole is more than 2 s.
    private static let holeNanos: Int64 = 1_000_000

    /// Nil for a monitor.
    private let files: TakeFiles?
    private let report: @Sendable (Report) -> Void
    /// The device layout of the next records. Its UID and name stay those of `init` (W4).
    private(set) var device: InputDevice
    /// An app source: the routed channels count from the last input buffer, because the tap
    /// stream comes after the inputs of the main sub-device (probe P13).
    private let routesLastChannels: Bool
    private var outputs: [Output]
    /// The open segment of every track, or nil between segments.
    private var segment: Segment?
    /// The number of the last segment that opened, for any track.
    private var segments = 0
    /// The device frames of the take that the writer handled: records and silence.
    private var deviceFrames: Int64 = 0
    private var wavFrames = 0.0  // `deviceFrames` at the session rate.
    /// The cause of the first gap of each arm.
    var gaps: [Int: TakeResult.Gap] = [:]
    /// The journal of the `disk write-failed` lines (decision 0059).
    private let log: DiagnosticLog
    /// The forward sample-time jumps for the `device input-gap` lines of the writer.
    var inputGaps = LineLimit()

    init(
        device: InputDevice, tracks: [(arm: Int, channels: Route.Channels)], files: TakeFiles?,
        report: @escaping @Sendable (Report) -> Void, routesLastChannels: Bool = false, log: DiagnosticLog = .disabled
    ) {
        self.device = device
        self.log = log
        self.routesLastChannels = routesLastChannels
        self.files = files
        self.report = report
        outputs = tracks.map { Output(arm: $0.arm, channels: $0.channels.numbers) }
        use(device)
    }

    var arms: [Int] { outputs.map(\.arm) }

    /// The arms whose segment closed on a write error and has not opened again.
    var failedArms: Set<Int> { Set(outputs.filter { $0.failedAt != nil }.map(\.arm)) }

    /// The highest routed channel: the mixdown channel count of an app source.
    var routedWidth: Int { outputs.flatMap(\.channels).max() ?? 0 }

    /// The take number of the reports: 0 for a monitor.
    var take: Int { files?.take ?? 0 }

    /// The 24-bit WAV bytes of every track at the session rate so far. ponytail: it counts a track
    /// with an error too, so the disk rule stops a little early.
    var wavBytes: Int64 {
        wavFileBytes(frames: Int64(wavFrames.rounded(.up)), channels: outputs.reduce(0) { $0 + $1.channels.count })
    }

    func hasRoutedChannels(_ device: InputDevice) -> Bool {
        outputs.allSatisfy { $0.channels.allSatisfy { $0 <= device.channelCount } }
    }

    /// Takes `channels` (the channel count of each buffer) as the layout of the next records.
    /// False, with no change, when a routed channel is not in it.
    mutating func use(channels: [Int]) -> Bool {
        guard
            let changed = InputDevice(
                uid: device.uid, name: device.name, nominalRate: device.nominalRate,
                availableRates: device.availableRates, channelsPerBuffer: channels, latency: device.latency),
            hasRoutedChannels(changed)
        else { return false }
        use(changed)
        return true
    }

    /// Takes the rate, the latency, and the layout of `found` for the next records. The UID and
    /// the name stay, so each segment of an app source has `app:<bundle ID>` and the app name,
    /// not the facts of a new aggregate (W4). The caller checks the routed channels.
    mutating func use(_ found: InputDevice) {
        device =
            InputDevice(
                uid: device.uid, name: device.name, nominalRate: found.nominalRate,
                availableRates: found.availableRates, channelsPerBuffer: found.channelsPerBuffer,
                latency: found.latency) ?? found
        let channels = device.channelsPerBuffer.enumerated().flatMap { buffer, count in
            (0..<count).map { (buffer: buffer, channel: $0) }
        }
        let first = routesLastChannels ? channels.count - routedWidth : 0
        for index in outputs.indices {
            outputs[index].sources = outputs[index].channels.map { channels[first + $0 - 1] }
        }
    }

    /// Holds `record` for the files. False when it drops the record: its byte sizes do not match
    /// its layout, or its layout has no routed channel. A record of a new layout ends the
    /// segment, and the tracks take its layout.
    mutating func write(_ record: InputRecord) -> Bool {
        guard record.frameCount > 0 else { return true }
        let layout = record.channelsPerBuffer
        guard zip(record.buffers, layout).allSatisfy({ $0.count == record.frameCount * $1 }) else {
            endSegment()
            return false
        }
        if layout != device.channelsPerBuffer {
            endSegment()
            guard use(channels: layout) else { return false }
        }
        // A monitor writes no file.
        guard files != nil else {
            for index in outputs.indices { _ = samples(index, of: record) }
            return true
        }
        if let segment {
            // An IO stall: the silence fill or a new segment takes the jump.
            let jump = Int64((record.sampleTime - segment.nextSampleTime).rounded())
            if jump > 0 { inputGaps.add(jump, at: .now) }
            if segment.breaks(at: record) { endSegment() }
        }
        if segment == nil { open(at: record) }
        guard var current = segment else { return true }

        // A forward jump of 2 s or less gets silence. The file holds the silence, so the span
        // takes it too.
        let gap = Int((record.sampleTime - current.nextSampleTime).rounded())
        if gap > 0 {
            let silenceStart = record.hostTimeNanos &- Self.nanoseconds(frames: gap, rate: current.rate)
            for index in outputs.indices {
                commit(index)
                let silence = [Float](repeating: 0, count: gap * outputs[index].sources.count)
                let filled = write(index) { writer in
                    try silence.withUnsafeBufferPointer { try writer.write($0, frames: gap) }
                }
                if filled { extend(index, from: silenceStart, to: record.hostTimeNanos) }
            }
            current.fileFrame += Int64(gap)
            deviceFrames += Int64(gap)
        }

        let second = Int64(current.rate.rounded())
        // A track with an error opens its next segment after 1 s of device frames.
        for index in outputs.indices {
            guard let failed = outputs[index].failedAt, deviceFrames - failed >= second else { continue }
            if open(index, at: record, fileFrame: current.fileFrame) {
                report(.state(take: take, arm: outputs[index].arm, .recording, status: nil))
            }
        }
        let checkpoint = Checkpoint(
            fileFrame: current.fileFrame, sampleTime: record.sampleTime, hostTimeNanos: record.hostTimeNanos)
        let due = current.fileFrame >= current.nextCheckpoint
        for index in outputs.indices where outputs[index].writer != nil && (due || outputs[index].checkpointed == nil) {
            self.checkpoint(index, checkpoint)
        }
        while current.nextCheckpoint <= current.fileFrame { current.nextCheckpoint += second }
        current.last = checkpoint
        let end = record.hostTimeNanos &+ Self.nanoseconds(frames: record.frameCount, rate: record.nominalRate)
        for index in outputs.indices {
            let samples = samples(index, of: record)
            guard outputs[index].writer != nil else { continue }
            outputs[index].held.add(samples, frames: record.frameCount, from: record.hostTimeNanos, to: end)
        }
        current.fileFrame += Int64(record.frameCount)
        deviceFrames += Int64(record.frameCount)
        wavFrames += Double(gap + record.frameCount) * (files?.sampleRate ?? current.rate) / current.rate
        current.nextSampleTime = record.sampleTime + Double(record.frameCount)
        current.remember(record)
        if current.fileFrame >= current.nextFlush {
            commit()
            do throws(CaptureError) { try files?.checkFolder() } catch { each { _ in throw error } }
            each { try $0.flush() }
            current.nextFlush = current.fileFrame + 5 * second
        }
        segment = current
        return true
    }

    /// The interleaved samples of the track of output `index` in `record`. It also takes them into
    /// the peak and the RMS of the arm.
    private mutating func samples(_ index: Int, of record: InputRecord) -> [Float] {
        let sources = outputs[index].sources
        var samples = [Float](repeating: 0, count: record.frameCount * sources.count)
        for (position, source) in sources.enumerated() {
            let buffer = record.buffers[source.buffer]
            let width = device.channelsPerBuffer[source.buffer]
            for frame in 0..<record.frameCount {
                samples[frame * sources.count + position] = buffer[frame * width + source.channel]
            }
        }
        outputs[index].peak = samples.reduce(outputs[index].peak) { max($0, abs($1)) }
        // One site for each rate change: a reattach and an in-place change both reach the records.
        let rate = Int(record.nominalRate.rounded())
        if outputs[index].loudness?.sampleRate != rate {
            outputs[index].loudness = ChannelLayout(channelCount: sources.count).flatMap {
                LoudnessMeter(sampleRate: rate, layout: $0)
            }
        }
        samples.withUnsafeBufferPointer { outputs[index].loudness?.feed(interleaved: $0) }
        // The block of level 0 of `Peaks`.
        let block = Peaks.binFrames[0] * sources.count
        for start in stride(from: 0, to: samples.count, by: block) {
            let part = samples[start..<min(start + block, samples.count)]
            let rms = (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
            outputs[index].rms = max(outputs[index].rms, rms)
        }
        return samples
    }

    /// Adds the host span `start..<end`, which the writer of output `index` wrote, to the span of
    /// its arm.
    private mutating func extend(_ index: Int, from start: UInt64, to end: UInt64) {
        guard !outputs[index].spanStopped else { return }
        outputs[index].written = Self.union(outputs[index].written, start, end)
    }

    /// The device latency in nanoseconds at the nominal rate. It is signed and holds no host time.
    var latencyNanos: Int64 { device.latencyNanos }

    /// The level of each arm since the last call, and a new start. The short-term value is the
    /// current one of the meter, also after a drain with no record. The meters keep no blocks.
    mutating func takeLevels() -> [Int: ArmLevel] {
        defer {
            for index in outputs.indices {
                outputs[index].loudness?.blocks.removeAll()
                outputs[index].peak = 0
                outputs[index].rms = 0
                outputs[index].written = nil
                outputs[index].spanStopped = false
            }
        }
        return Dictionary(
            uniqueKeysWithValues: outputs.map {
                (
                    $0.arm,
                    ArmLevel(
                        peak: $0.peak, rms: $0.rms, written: Self.range($0.written), shortTerm: $0.loudness?.shortTerm)
                )
            })
    }

    /// Tests only: the 400 ms blocks that the meters keep.
    var loudnessBlocks: Int { outputs.reduce(0) { $0 + ($1.loudness?.blocks.count ?? 0) } }

    #if DEBUG
        /// Tests only: for each arm, the CAF appends and the frames of the largest append of the
        /// segment writers that closed.
        private(set) var appendStats: [Int: (count: Int, largest: Int)] = [:]
    #endif

    /// Tests only: adds the appends of the writer of output `index` to `appendStats`.
    private mutating func countAppends(_ index: Int) {
        #if DEBUG
            guard let writer = outputs[index].writer else { return }
            let old = appendStats[outputs[index].arm] ?? (0, 0)
            appendStats[outputs[index].arm] = (old.count + writer.appends, max(old.largest, writer.largestAppend))
        #endif
    }

    /// Opens a segment for every track that has no error. A track with an error waits for its
    /// 1 s of device frames.
    private mutating func open(at record: InputRecord) {
        // No file holds the frames of a host hole before the new segment.
        for index in outputs.indices {
            guard let span = outputs[index].written else { continue }
            if nanos(from: span.end, to: record.hostTimeNanos) > Self.holeNanos { outputs[index].spanStopped = true }
        }
        segments += 1
        segment = Segment(first: record)
        for index in outputs.indices where outputs[index].failedAt == nil {
            open(index, at: record, fileFrame: 0, number: segments)
        }
    }

    /// Opens the next segment number for the track of output `index`, whose file starts at
    /// `fileFrame` of the device segment. An open error is a write error.
    @discardableResult
    private mutating func open(_ index: Int, at record: InputRecord, fileFrame: Int64, number: Int? = nil) -> Bool {
        // `write` opens no segment for a monitor.
        guard let files else { return false }
        if number == nil { segments += 1 }
        let header = CaptureHeader(
            deviceUID: device.uid, deviceName: device.name, nominalRate: record.nominalRate,
            availableRates: device.availableRates, channelCount: outputs[index].sources.count,
            latency: device.latency, firstSampleTime: record.sampleTime, firstHostTimeNanos: record.hostTimeNanos)
        let name = SegmentName(take: take, arm: outputs[index].arm, segment: number ?? segments)
        let capture: URL
        do throws(SessionFileError) {
            capture = try files.folder()
        } catch {
            fail(index, status: error.captureStatus)
            return false
        }
        do {
            outputs[index].use(
                try SegmentWriter(folder: capture, name: name, header: header, pathCheck: files.pathCheck))
        } catch {
            fail(index, status: error.status)
            return false
        }
        outputs[index].offset = fileFrame
        outputs[index].checkpointed = nil
        outputs[index].failedAt = nil
        return true
    }

    /// Writes `checkpoint` of the device segment to the sidecar of output `index`, at its file
    /// frame.
    private mutating func checkpoint(_ index: Int, _ checkpoint: Checkpoint) {
        commit(index)
        let frame = checkpoint.fileFrame - outputs[index].offset
        write(index) { writer in
            try writer.checkpoint(
                Checkpoint(fileFrame: frame, sampleTime: checkpoint.sampleTime, hostTimeNanos: checkpoint.hostTimeNanos)
            )
        }
        outputs[index].checkpointed = frame
    }

    /// Writes the held frames, then the checkpoint of the last record where the sidecar does not
    /// have it, and closes the segment of every track.
    mutating func endSegment() {
        commit()
        guard let current = segment else { return }
        for index in outputs.indices {
            guard let last = current.last, outputs[index].writer != nil,
                outputs[index].checkpointed != last.fileFrame - outputs[index].offset
            else { continue }
            checkpoint(index, last)
        }
        each { try $0.close() }
        for index in outputs.indices {
            countAppends(index)
            outputs[index].dropWriter()
        }
        segment = nil
    }

    /// Writes the held frames of every track with one append for each file. The drain calls it
    /// after its last record.
    mutating func commit() {
        for index in outputs.indices { commit(index) }
    }

    /// Appends the held frames of output `index`. Only a whole append gives them a span and
    /// clears them; after a write error, `fail` clears them, so none counts as written.
    mutating func commit(_ index: Int) {
        guard outputs[index].held.frames > 0, let writer = outputs[index].writer else { return }
        // The append reads the stored samples with no copy, so the clear reuses their buffer.
        let appended = Result { try outputs[index].held.write(to: writer) }
        guard write(index, { _ in try appended.get() }) else { return }
        if let span = outputs[index].held.span { extend(index, from: span.start, to: span.end) }
        outputs[index].held.clear()
    }

    private mutating func each(_ body: (SegmentWriter) throws -> Void) {
        for index in outputs.indices { write(index, body) }
    }

    /// Runs `body` on the segment of output `index`. A write error closes that segment; the
    /// frames on disk stay. True when `body` ran with no error.
    @discardableResult
    private mutating func write(_ index: Int, _ body: (SegmentWriter) throws -> Void) -> Bool {
        guard let writer = outputs[index].writer else { return false }
        do {
            try body(writer)
            return true
        } catch {
            try? writer.close()
            fail(index, status: (error as? CaptureError)?.status ?? 0)
            return false
        }
    }

    /// The track of output `index` has no segment until 1 s of device frames from now: report
    /// `.writeFailed` with the raw status, and record the gap.
    private mutating func fail(_ index: Int, status: Int32) {
        countAppends(index)
        outputs[index].dropWriter()
        outputs[index].failedAt = deviceFrames
        outputs[index].spanStopped = true
        let arm = outputs[index].arm
        gaps[arm] = gaps[arm] ?? .writeFailed
        log.note(
            .disk, "write-failed", level: .error,
            ["device": .text(device.name), "arm": .number(Int64(arm)), "status": .status(status)])
        report(.state(take: take, arm: arm, .writeFailed, status: status))
    }
}
