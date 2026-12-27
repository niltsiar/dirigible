import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The peak compute of decision 0017 (timeline-view criterion 1).
struct PeakComputeTests {
    static let stamp = FileStamp(size: 1, seconds: 2, nanoseconds: 3)

    /// The peaks of a pool file of `package`, with a pause that always goes on.
    static func compute(_ package: MixPackage, _ id: FileID) async throws -> Peaks {
        let file = try AVAudioFile(forReading: package.url.appending(path: "Clips/\(id.rawValue).wav"))
        return try await computePeaks(file, stamp: stamp) { .go }
    }

    /// A DC level per 256-frame bin: bins 0..<16 hold 1/16, 2/16, 3/16, 4/16 in turn, bins
    /// 16..<432 are silent, and bins 432..<512 hold 4/16. A level k/16 stores k x 2^28.
    static func steps() throws -> MixPackage {
        let package = try MixPackage()
        var samples = [Float](repeating: 0, count: 131_072)
        for bin in 0..<16 {
            for frame in bin * 256..<(bin + 1) * 256 { samples[frame] = Float(bin % 4 + 1) / 16 }
        }
        for frame in 432 * 256..<131_072 { samples[frame] = 0.25 }
        try package.addFile("steps", channels: [samples])
        return package
    }

    /// A truncated WAV opens with its real length (probe E6e); the compute stops there.
    @Test func aShortReadStopsAtTheRealLength() async throws {
        let package = try MixPackage()
        try package.addFile("short", channels: [[Float](repeating: 0.25, count: 48_000)])
        let real = try package.truncate("short", toBytes: 30_000)

        let peaks = try await Self.compute(package, "short")

        #expect(real > 0 && real < 48_000)
        #expect(peaks.frames == Frames(real))
        #expect(peaks.levels[0].count == (real + 255) / 256)
    }

    /// An imported 32-bit float WAV can hold a NaN sample. 1024 frames of 0.25 with a NaN at
    /// frame 300: the compute does not trap, the RMS of bin 1 is 0, and the other bins keep 0.25.
    @Test func aNaNSampleInAFloatWAVDoesNotTrap() async throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: "nan.wav")
        var samples = [Float](repeating: 0.25, count: 1024)
        samples[300] = .nan
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            ]
            let file = try AVAudioFile(
                forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
            buffer.frameLength = 1024
            buffer.floatChannelData![0].update(from: samples, count: 1024)
            try file.write(from: buffer)
        }

        let peaks = try await computePeaks(try AVAudioFile(forReading: url), stamp: Self.stamp) { .go }

        let quarter = PeakColumn(peak: 1_073_741_824, rms: 1_073_741_824)
        #expect(peaks.levels[0].count == 4)
        #expect([peaks.levels[0][0], peaks.levels[0][2], peaks.levels[0][3]] == [quarter, quarter, quarter])
        #expect(peaks.levels[0][1].rms == 0)
    }

    /// A value at or below 0, and NaN, is 0; a value at or above 1 is `UInt32.max`.
    @Test(
        arguments: [
            (.nan, 0), (-.nan, 0), (-0.5, 0), (-.infinity, 0), (0, 0), (0.25, 1_073_741_824), (1, .max), (2, .max),
            (.infinity, .max),
        ] as [(Float, UInt32)])
    func quantizeNeverTraps(value: Float, expected: UInt32) {
        #expect(quantize(value) == expected)
    }

    /// A pause that waited: the file can have changed during the take, so the pass opens it again.
    @Test func aWaitRestartsTheCompute() async throws {
        let package = try MixPackage()
        try package.addFile("a", channels: [[Float](repeating: 0.25, count: 600_000)])
        let file = try AVAudioFile(forReading: package.url.appending(path: "Clips/a.wav"))
        let calls = StepCounter(fails: { $0 >= 2 })

        await #expect(throws: PeakError.restart) {
            try await computePeaks(file, stamp: Self.stamp) { calls.next() ? .waited : .go }
        }
        #expect(calls.calls == 2)
    }
}
