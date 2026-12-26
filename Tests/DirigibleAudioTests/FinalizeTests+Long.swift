import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The conversion of a segment of more than 2^32 frames: 24.9 h at 48 kHz.
extension FinalizeTests {
    private static let longFrames: AVAudioFramePosition = 4_294_968_296

    /// Converts the CAF of an open segment of `longFrames` frames: a tone of 2 s, a hole, and `tail`.
    /// The file is sparse, and a test must not read the hole of 17 GB.
    private func convertLong(
        tail: [Float] = [], _ configure: (inout ClipConversion) -> Void
    ) throws -> (length: Int, gain: Gain)? {
        let writer = try package.segment(samples: sine(seconds: 2, rate: 48_000), open: true)
        let caf = package.capture.appending(path: "take1-1-1.caf")
        let file = try FileHandle(forUpdating: caf)
        // A closed writer gives the CAF the data size of the tone, which hides the added frames.
        defer { withExtendedLifetime((writer, file)) {} }
        let end = try file.seekToEnd() + UInt64(Self.longFrames - 96_000) * 4
        try file.truncate(atOffset: end)
        try file.seek(toOffset: end - UInt64(tail.count) * 4)
        try file.write(contentsOf: tail.withUnsafeBytes { Data($0) })

        let input = try AVAudioFile(forReading: caf)
        try #require(input.length == Self.longFrames)
        var conversion = ClipConversion(
            package: package.url, wav: "Clips/take1-1-1.wav", blockFrames: 65_536, readFault: nil,
            unreadable: { .readFailed(file: "Capture/take1-1-1.caf", errno: $0) }, channels: 1)
        configure(&conversion)
        return try conversion.convert(
            input, file: file.fileDescriptor, from: 48_000, to: 48_000,
            into: package.url.appending(path: "Clips/take1-1-1.wav"))
    }

    /// The cancel before block 1 ends the read. The progress shows that block 0 is a full block.
    @Test func aSegmentOver32BitsOfFramesIsReadInFullBlocks() throws {
        let cancel = StepCounter { $0 > 1 }
        var reports: [Double] = []

        let result = try convertLong { conversion in
            conversion.isCancelled = { cancel.next() }
            conversion.progress = { reports.append($0) }
        }

        #expect(result?.length == nil)
        #expect(cancel.calls == 2)
        // Pass 1 of a float input gives half of the read fraction: 65,536 frames.
        #expect(reports == [0.5 * 65_536 / 4_294_968_296])
    }

    @Test func theFramesOver32BitsKeepTheirSamples() throws {
        let tail = sine(seconds: 131_072 / 48_000, rate: 48_000, frequency: 500)

        let result = try convertLong(tail: tail) { $0.span = Self.longFrames - 131_072..<Self.longFrames }

        #expect(result?.length == 131_072)
        let wav = try readAudio(package.url.appending(path: "Clips/take1-1-1.wav")).samples
        #expect(wav.count == 131_072)
        let error = zip(wav, tail).map { abs($0 - $1) }.largestError() ?? 1
        #expect(error <= 0x1p-22)
    }
}
