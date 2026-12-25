import DirigibleCore
import Foundation

@testable import DirigibleAudio

/// The host time of the start of take 1.
let takeStart: UInt64 = 1_000_000_000_000

extension TemporaryPackage {
    /// Writes a closed segment of take `take` for arm `arm` with the real writer. Its first frame is
    /// at `firstHost`, and each checkpoint is `late` nanoseconds after its frame on a clock at 48 kHz.
    /// `samples` is interleaved; the default is 2.0 s at 0.25.
    func writeSegment(
        take: Int = 1, arm: Int, deviceUID: String = "usb-1", channels: Int = 1, firstHost: UInt64 = takeStart,
        checkpoints: [(frame: Int, late: UInt64)] = [(0, 0)], samples: [Float]? = nil
    ) throws {
        let capture = url.appending(path: "Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let header = CaptureHeader(
            deviceUID: deviceUID, deviceName: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000],
            channelCount: channels, latency: 0, firstSampleTime: 0, firstHostTimeNanos: firstHost)
        let writer = try SegmentWriter(
            folder: capture, name: SegmentName(take: take, arm: arm, segment: 1), header: header)
        for (frame, late) in checkpoints {
            try writer.checkpoint(
                Checkpoint(
                    fileFrame: Int64(frame), sampleTime: Double(frame),
                    hostTimeNanos: firstHost + UInt64(frame) * 62_500 / 3 + late))
        }
        let samples = samples ?? [Float](repeating: 0.25, count: 96_000 * channels)
        try samples.withUnsafeBufferPointer { try writer.write($0, frames: samples.count / channels) }
        try writer.close()
    }
}
