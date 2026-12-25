import AVFoundation
import Testing

/// A deinterleaved Float32 buffer of `channels`, all of one length.
public func pcmBuffer(
    _ channels: [[Float]], rate: Double = 48_000, sourceLocation: SourceLocation = #_sourceLocation
) throws -> AVAudioPCMBuffer {
    let format = try #require(
        AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels.count)),
        sourceLocation: sourceLocation)
    let buffer = try #require(
        AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(channels[0].count)),
        sourceLocation: sourceLocation)
    buffer.frameLength = AVAudioFrameCount(channels[0].count)
    for (index, samples) in channels.enumerated() {
        samples.withUnsafeBufferPointer {
            buffer.floatChannelData![index].update(from: $0.baseAddress!, count: $0.count)
        }
    }
    return buffer
}

/// Writes a 32-bit float WAV of `channels`, so a read gives the samples back exactly. The file is
/// closed at the return, so its header has the length.
public func writeFloatWAV(
    _ url: URL, _ channels: [[Float]], rate: Double = 48_000, sourceLocation: SourceLocation = #_sourceLocation
) throws {
    let buffer = try pcmBuffer(channels, rate: rate, sourceLocation: sourceLocation)
    try AVAudioFile(forWriting: url, settings: buffer.format.settings).write(from: buffer)
}

/// Writes a mono 24-bit WAV at 48 kHz of `length` frames in blocks from `samples`.
public func writeWAV(
    _ url: URL, length: Int, sourceLocation: SourceLocation = #_sourceLocation, samples: (Range<Int>) -> [Float]
) throws {
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    ]
    let file = try AVAudioFile(
        forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let block = 1 << 20
    let buffer = try #require(
        AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(block)),
        sourceLocation: sourceLocation)
    for first in stride(from: 0, to: length, by: block) {
        let frames = samples(first..<min(first + block, length))
        buffer.frameLength = AVAudioFrameCount(frames.count)
        buffer.floatChannelData![0].update(from: frames, count: frames.count)
        try file.write(from: buffer)
    }
}

/// A 16-bit PCM WAV of silence with `channels` channels, written byte by byte, so a channel count
/// with no standard layout is possible.
public func writePCM16WAV(_ url: URL, channels: Int, rate: Int = 48_000, frames: Int) throws {
    var data = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let bytes = frames * channels * 2
    data.append(contentsOf: Array("RIFF".utf8))
    append(UInt32(36 + bytes))
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(channels))
    append(UInt32(rate))
    append(UInt32(rate * channels * 2))
    append(UInt16(channels * 2))
    append(UInt16(16))
    data.append(contentsOf: Array("data".utf8))
    append(UInt32(bytes))
    data.append(Data(count: bytes))
    try data.write(to: url)
}
