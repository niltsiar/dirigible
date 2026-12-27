import AVFoundation
import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Interleaved sine samples with amplitude 0.5. Channel `c` has the frequency
/// `frequency * (c + 1)`, so a test can tell the channels apart.
func sine(seconds: Double, rate: Double, channels: Int = 1, frequency: Double = 1000) -> [Float] {
    let frames = Int((seconds * rate).rounded())
    var samples = [Float](repeating: 0, count: frames * channels)
    for frame in 0..<frames {
        for channel in 0..<channels {
            let phase = 2 * Double.pi * frequency * Double(channel + 1) * Double(frame) / rate
            samples[frame * channels + channel] = Float(0.5 * sin(phase))
        }
    }
    return samples
}

/// Counts the calls of a test step and throws on the calls that `fails` names (1-based).
final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let fails: @Sendable (Int) -> Bool

    init(fails: @escaping @Sendable (Int) -> Bool = { _ in false }) { self.fails = fails }

    var calls: Int { lock.withLock { count } }

    /// Adds one call. True when this call must fail.
    func next() -> Bool {
        fails(
            lock.withLock { () -> Int in
                count += 1
                return count
            })
    }
}

/// The frames of an audio file as `AVAudioFile` reads them, interleaved. It reads in blocks: one
/// read of the whole length of an unclosed CAF gives fewer frames (probe 2026-09-24: 95232 of
/// 96000), and reads in blocks give all of them.
func readAudio(_ url: URL) throws -> (rate: Double, bits: Int?, samples: [Float]) {
    let file = try AVAudioFile(forReading: url)
    let channels = Int(file.processingFormat.channelCount)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
    var samples: [Float] = []
    samples.reserveCapacity(Int(file.length) * channels)
    while file.framePosition < file.length {
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        let data = try #require(buffer.floatChannelData)
        let frames = Int(buffer.frameLength)
        if channels == 1 {
            samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: frames))
            continue
        }
        for frame in 0..<frames {
            for channel in 0..<channels { samples.append(data[channel][frame]) }
        }
    }
    return (file.fileFormat.sampleRate, file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, samples)
}

/// Writes `digit` over byte 7 of the file at `url`: the version digit of a sidecar or anchor
/// magic (decision 0024 P9).
func setMagicDigit(_ url: URL, _ digit: String) throws {
    let handle = try FileHandle(forWritingTo: url)
    try handle.seek(toOffset: 7)
    try handle.write(contentsOf: Data(digit.utf8))
    try handle.close()
}

/// The host time of the take start in the take packages: 1000 s after boot.
let takeStart: UInt64 = 1_000_000_000_000

/// The default host device of `writeShow`: 48 kHz, mono, with no latency.
let usbMic = InputDevice(
    uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
    latency: 0)!

/// A device of two channels at 48 kHz, with no latency.
let duoInput = InputDevice(
    uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
    latency: 0)!

/// Writes `Show.dirigible` in `folder` and returns its URL: a session at 48 kHz with the mono track
/// `t1` (Host) on `host` and, with `guest`, the track `t2` (Guest).
func writeShow(
    in folder: TemporaryFolder, host: Route = .device(uid: "mic", channels: .mono(1)),
    guest: (layout: ChannelLayout, route: Route)? = nil
) throws -> URL {
    let url = folder.url.appending(path: "Show.dirigible")
    var session = Session(sampleRate: 48_000)
    try session.addTrack("t1", name: "Host", layout: .mono)
    try session.setRoute(host, track: "t1")
    if let guest {
        try session.addTrack("t2", name: "Guest", layout: guest.layout)
        try session.setRoute(guest.route, track: "t2")
    }
    try session.write(to: url)
    return url
}

/// A package with tracks and a `<recording>` in `session.xml`, and segments made by the real
/// `SegmentWriter`. It is removed at deinit.
final class TakePackage {
    let folder: TemporaryFolder
    let url: URL
    var capture: URL { url.appending(path: "Capture") }

    init(
        tracks: [(TrackID, ChannelLayout)] = [("t1", .mono)], take: Int = 1, playhead: Frames = 96_000
    ) throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        for (id, layout) in tracks { try session.addTrack(id, name: id.rawValue, layout: layout) }
        try session.setRecording(
            Recording(
                take: take, playheadFrame: playhead, takeStartHostTimeNanos: takeStart,
                armedTracks: tracks.map(\.0)))
        try session.write(to: url)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
    }

    /// A pending take of the mono tracks `t1` (a sine of 1 kHz) and `t2` (500 Hz), 2 s each.
    static func twoTracks() throws -> TakePackage {
        let package = try TakePackage(tracks: [("t1", .mono), ("t2", .mono)])
        try package.segment(arm: 1, samples: sine(seconds: 2, rate: 48_000))
        try package.segment(arm: 2, samples: sine(seconds: 2, rate: 48_000, frequency: 500))
        return package
    }

    func read() throws -> Session { try Session(contentsOf: url) }

    static func header(
        rate: Double = 48_000, channels: Int = 1, latency: Int = 48, firstHost: UInt64 = takeStart + 10_000_000
    ) -> CaptureHeader {
        CaptureHeader(
            deviceUID: "usb-1", deviceName: "USB Mic", nominalRate: rate, availableRates: [rate...rate],
            channelCount: channels, latency: latency, firstSampleTime: 512, firstHostTimeNanos: firstHost)
    }

    /// Checkpoints at frame 0, at each whole second, and at the last frame, on a clock that runs
    /// at `realRate` (default: the header rate).
    static func checkpoints(frames: Int, header: CaptureHeader, realRate: Double? = nil) -> [Checkpoint] {
        let rate = realRate ?? header.nominalRate
        let second = Int(rate.rounded())
        return (Array(stride(from: 0, to: frames, by: second)) + [frames - 1]).map { frame in
            Checkpoint(
                fileFrame: Int64(frame), sampleTime: header.firstSampleTime + Double(frame),
                hostTimeNanos: header.firstHostTimeNanos + UInt64((Double(frame) / rate * 1e9).rounded()))
        }
    }

    /// Writes one segment with the real writer. It closes the writer unless `open` is true; the
    /// caller then keeps the returned writer alive as a crashed process.
    @discardableResult
    func segment(
        take: Int = 1, arm: Int = 1, segment: Int = 1, header: CaptureHeader = TakePackage.header(), samples: [Float],
        checkpoints: [Checkpoint]? = nil, open: Bool = false
    ) throws -> SegmentWriter {
        let frames = samples.count / header.channelCount
        let writer = try SegmentWriter(
            folder: capture, name: SegmentName(take: take, arm: arm, segment: segment), header: header)
        for checkpoint in checkpoints ?? Self.checkpoints(frames: frames, header: header) {
            try writer.checkpoint(checkpoint)
        }
        try samples.withUnsafeBufferPointer { try writer.write($0, frames: frames) }
        if !open { try writer.close() }
        return writer
    }
}

/// Records of `frames` frames from interleaved samples. `buffers[i]` holds the samples of buffer
/// `i` with `layout[i]` channels. The host time runs at `rate` from `hostStart`.
func records(
    _ buffers: [[Float]], layout: [Int], rate: Double, frames: Int = 512, sampleStart: Double = 0,
    hostStart: UInt64 = takeStart
) -> [InputRecord] {
    let total = buffers[0].count / layout[0]
    return stride(from: 0, to: total, by: frames).map { start in
        let count = min(frames, total - start)
        return InputRecord(
            sampleTime: sampleStart + Double(start), hostTimeNanos: hostStart + UInt64(Double(start) / rate * 1e9),
            frameCount: count, nominalRate: rate,
            buffers: zip(buffers, layout).map { buffer, channels in
                Array(buffer[(start * channels)..<((start + count) * channels)])
            })!
    }
}

/// Records at 48 kHz of a 1 kHz sine of amplitude 0.5 on channel 1 of `channels`, the other
/// channels silent. A live meter reads 0 at the first drain after the last record, so the tone
/// runs 10 s past the hang bound: a main-actor stall shorter than the bound cannot hide it from a
/// poll. The detach of a release or a stop ends the sends. A record of 480 frames holds 10 whole
/// periods, so all records share one buffer.
func meterTone(channels: Int) -> [InputRecord] {
    var samples = [Float](repeating: 0, count: channels * 480)
    for (frame, value) in sine(seconds: 0.01, rate: 48_000).enumerated() { samples[frame * channels] = value }
    let count = Int(((waitBound + .seconds(10)) / .milliseconds(10)).rounded(.up))
    return (0..<count).map { index in
        InputRecord(
            sampleTime: Double(index * 480), hostTimeNanos: takeStart + UInt64(index) * 10_000_000, frameCount: 480,
            nominalRate: 48_000, buffers: [samples])!
    }
}

/// Runs `body` off the main actor, so a slow child process or disk write does not hold the
/// main-actor tests that measure time.
@concurrent nonisolated func offMainActor(_ body: @Sendable () throws -> Void) async throws { try body() }

/// Runs `body` on a utility GCD thread, as `Studio` runs an export. An AAC export waits for the
/// AVFoundation writer, which does not finish while each thread of the Swift concurrency pool
/// waits (tests in parallel).
func onUtilityThread<Value: Sendable, Failure: Error>(
    _ body: @escaping @Sendable () throws(Failure) -> Value
) async throws(Failure) -> Value {
    let result = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            continuation.resume(returning: Result { () throws(Failure) in try body() })
        }
    }
    return try result.get()
}

/// Waits until the writer drained the ring of the current input of `uid`.
@MainActor
func drained(_ hal: TestHAL, _ uid: String) async {
    await until("the ring of \(uid) is not empty") { hal.current(uid)?.ring.isEmpty ?? true }
}

/// Waits until the host clock is `seconds` past the saved take start. Synthetic records in a
/// burst run ahead of the clock, and a stop ends the take at the host time of the stop (E1).
@MainActor
func passTakeTime(_ studio: Studio, seconds: Double) async throws {
    let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
    let end = start &+ UInt64(seconds * 1e9)
    while hostNanosNow() < end { try await Task.sleep(for: .milliseconds(20)) }
}

/// Waits until the disk watch of `studio` starts two more checks, or until take 1 ends. `checks`
/// counts the reads of the free space. The watch starts the second check only when the first one
/// did not stop the take.
@MainActor
func untilTwoDiskChecks(_ studio: Studio, _ checks: StepCounter) async {
    let seen = checks.calls
    await until("the disk watch made no two checks") {
        checks.calls >= seen + 2 || studio.transport != .recording(take: 1)
    }
}

@MainActor
func clips(_ studio: Studio, _ track: TrackID) -> [Clip] { studio.session.track(track).map { Array($0.clips) } ?? [] }
