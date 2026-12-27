import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The peak cache file of decision 0017, version 2 (timeline-view criterion 2).
struct PeakFileTests {
    static let stamp = FileStamp(size: 1_036_804_096, seconds: 1_790_293_732, nanoseconds: 540_000_123)

    /// The peaks of 70,000 frames of a mono ramp at 48 kHz.
    static func peaks(stamp: FileStamp = stamp) async throws -> Peaks {
        let package = try MixPackage()
        try package.addFile("a", channels: [ramp(frames: 70_000)])
        let file = try AVAudioFile(forReading: package.url.appending(path: "Clips/a.wav"))
        return try await computePeaks(file, stamp: stamp) { .go }
    }

    static func decode(_ data: Data, stamp: FileStamp = stamp, channels: Int = 1, rate: Int = 48_000) -> Peaks? {
        PeakFile.decode(data, stamp: stamp, channels: channels, rate: rate)
    }

    /// Build values through the compute, encode, decode, and compare (the tdd writer and reader rule).
    @Test func aRandomEnvelopeRoundTrips() async throws {
        var random = SeededGenerator(seed: 17)
        for _ in 0..<4 {
            let channels = Int.random(in: 1...2, using: &random)
            let frames = Int.random(in: 1...300_000, using: &random)
            let envelope = (0..<channels).map { _ in
                (0..<frames).map { _ in
                    Float.random(in: -1...1, using: &random) * Float.random(in: 0...1, using: &random)
                }
            }
            let package = try MixPackage()
            try package.addFile("r", channels: envelope)
            let file = try AVAudioFile(forReading: package.url.appending(path: "Clips/r.wav"))
            let stamp = FileStamp(
                size: Int64.random(in: 0...(1 << 40), using: &random),
                seconds: Int.random(in: 0...(1 << 34), using: &random),
                nanoseconds: Int.random(in: 0..<1_000_000_000, using: &random))
            let peaks = try await computePeaks(file, stamp: stamp) { .go }

            let data = PeakFile.encode(peaks)

            #expect(data.count == 64 + 8 * peaks.levels.map(\.count).reduce(0, +))
            #expect(PeakFile.decode(data, stamp: stamp, channels: channels, rate: 48_000) == peaks)
        }
    }

    /// A WAV that changed after the compute (another size or mtime) is a miss.
    @Test func aStaleStampIsRefused() async throws {
        let data = PeakFile.encode(try await Self.peaks())
        let s = Self.stamp
        #expect(Self.decode(data, stamp: s) != nil)
        #expect(
            Self.decode(data, stamp: FileStamp(size: s.size + 1, seconds: s.seconds, nanoseconds: s.nanoseconds)) == nil
        )
        #expect(
            Self.decode(data, stamp: FileStamp(size: s.size, seconds: s.seconds + 1, nanoseconds: s.nanoseconds)) == nil
        )
        #expect(
            Self.decode(data, stamp: FileStamp(size: s.size, seconds: s.seconds, nanoseconds: s.nanoseconds + 1)) == nil
        )
    }

    /// The bin counts derive from the frames, so a frame count that does not match the bins
    /// gives another file size. A frame count over 2^40 needs a file over 17 GB, so the size
    /// check also refuses it; the largest count must not trap.
    @Test func aFileSizeThatDoesNotMatchTheFramesIsRefused() async throws {
        let data = PeakFile.encode(try await Self.peaks())
        func frames(_ value: UInt64) -> Data {
            var changed = data
            withUnsafeBytes(of: value.littleEndian) { changed.replaceSubrange(56..<64, with: $0) }
            return changed
        }
        let more = frames(70_000 + 256)
        #expect(Self.decode(frames(70_000 + 1)) != nil)
        #expect(Self.decode(frames(1 << 40 + 1)) == nil)
        #expect(Self.decode(frames(.max)) == nil)

        #expect(Self.decode(data.dropLast(8)) == nil)
        #expect(Self.decode(data + Data(count: 8)) == nil)
        #expect(Self.decode(data + Data(count: 2)) == nil)
        #expect(Self.decode(more) == nil)
        #expect(Self.decode(Data(data.prefix(63))) == nil)
    }
}
