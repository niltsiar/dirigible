import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// MP3 export through LAME (MP3 run criteria 6 to 12 and 17, decision 0034). Tolerances: a
/// length exact (the LAME tag gives the delay and the padding); a level ± 0.1 dB for a 997 Hz
/// sine; a file size ± 3 %.
struct MP3ExportTests {
    /// A 997 Hz sine at `rms` dBFS RMS.
    static func sine(seconds: Double, rms: Double = -20, rate: Int = 48_000) -> [Float] {
        let amplitude = 2.0.squareRoot() * pow(10, rms / 20)
        let frames = Int(seconds * Double(rate))
        return (0..<frames).map { Float(amplitude * sin(2 * Double.pi * 997 * Double($0) / Double(rate))) }
    }

    static func mp3(_ bitRate: BitRate = .k128, _ layout: ChannelLayout = .stereo, _ rate: ExportRate = .session)
        -> ExportOptions
    { ExportOptions(format: .mp3(bitRate), layout: layout, rate: rate) }

    static func size(_ url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    /// The package folder holds only the package: no export file and no temporary file.
    static func expectNoOutput(_ package: MixPackage, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: package.folder.url.path)
        #expect(names == ["Mix.dirigible"], "left: \(names)", sourceLocation: sourceLocation)
    }

    /// LAME aborts on an assert for a non-finite or very large sample (probe U8). The writer
    /// clamps each sample to ±64 and sets a non-finite sample to 0. One test for each case, so a
    /// control that aborts the process can run each case alone.
    @Test func aMixWithOneNaNExportsToMP3() throws {
        var samples = Self.sine(seconds: 4)
        samples[24_000] = .nan
        try Self.expectExactMP3(of: samples)
    }

    @Test func aHeld1e30MixExportsToMP3() throws {
        try Self.expectExactMP3(of: [Float](repeating: 1e30, count: 192_000))
    }

    /// Exports 4 s of `samples` to MP3 and expects the exact length. The pool file is a float
    /// CAF, so the mix holds each value.
    static func expectExactMP3(of samples: [Float], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let package = try MixPackage()
        try addFloatFile(package, "f1", samples)
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 192_000)

        let out = try ExportTests.read(ExportTests.export(package, 0..<192_000, mp3(), to: "mix.mp3"))

        #expect(out.length == 192_000, "the MP3 length is \(out.length), not 192000", sourceLocation: sourceLocation)
    }

    /// Writes `samples` as a mono 32-bit float CAF and adds it to the pool.
    static func addFloatFile(_ package: MixPackage, _ id: FileID, _ samples: [Float]) throws {
        let rate = Double(package.session.sampleRate)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        let path = "\(id.rawValue).caf"
        let file = try AVAudioFile(
            forWriting: package.url.appending(path: "\(clipsFolderName)/\(path)"), settings: format.settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        try package.session.addFile(AudioFile(id: id, path: path, layout: .mono, length: Frames(samples.count)))
    }
}
