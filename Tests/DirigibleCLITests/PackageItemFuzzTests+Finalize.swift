import AVFoundation
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The recovery of a take after a `take finalize` that exits 2 with the take placed.
extension PackageItemFuzzTests {
    /// The samples of the first channel of the audio file at `url`, up to 2^20 frames. A buffer of
    /// `file.length` frames reads fewer samples than the capture CAF of `pendingTake()` holds.
    static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 20))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}
