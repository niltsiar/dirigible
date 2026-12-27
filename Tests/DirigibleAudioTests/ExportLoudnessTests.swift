import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Run 9a criteria 6 to 11, 16, and 17: `exportMix` with a loudness target. The read-back is the
/// export file read as Float.
struct ExportLoudnessTests {
    /// A 1 kHz carrier at -20 dBFS with a 1 ms burst of an fs/4 sine at 1.0 FFS, 45 degrees, at
    /// 5, 10, and 15 s (criterion 8). Probe C8 reads I = -19.85 LUFS.
    static func bursts() -> [[Float]] {
        var samples = tone([(20, -20)])[0]
        for second in [5, 10, 15] {
            for index in 0..<48 { samples[second * 48_000 + index] += Float(sin(.pi / 2 * Double(index) + .pi / 4)) }
        }
        return [samples, samples]
    }

    static func options(_ loudness: LoudnessTarget?, _ layout: ChannelLayout = .stereo, bits: BitDepth = .bits24)
        -> ExportOptions
    { ExportOptions(format: .wav(bits), layout: layout, rate: .session, loudness: loudness) }

    static func expectGain(
        _ report: LoudnessReport?, _ expected: Double, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let gain = report?.gain.dB ?? .nan
        #expect(abs(gain - expected) <= 0.05, "the gain: \(gain) dB, not \(expected)", sourceLocation: sourceLocation)
    }

    /// With no limiting, each sample is the mix sample x the gain, at the same frame. The mix
    /// reads the clip from a 24-bit file, so it is the input.
    @Test func theLimiterIsTransparentUnderTheCeiling() throws {
        let export = try SearchedExportTests.export(tone([(20, -30)]), Self.options(.podcast))
        let input = try export.package.mix(0..<960_000)

        let gain = Float(pow(10, try #require(export.result.loudness).gain.dB / 20))
        let back = try ExportTests.read(export.url)
        #expect(back.length == 960_000, "the length: \(back.length)")
        for (out, source) in zip(back.channels, input) {
            #expect(
                maxError(out, source.map { $0 * gain }) <= 0x1p-22,
                "the gained mix differs: \(maxError(out, source.map { $0 * gain }))")
        }
    }

    /// 300 ms to 500 ms after each burst, the carrier has the level it had before the burst.
    @Test func theLimiterReleases() throws {
        let export = try SearchedExportTests.export(Self.bursts(), Self.options(.podcast))
        let back = try ExportTests.read(export.url).channels[0]
        withExtendedLifetime(export.package) {}

        for second in [5, 10, 15] {
            let before = Array(back[(second * 48_000 - 24_000)..<(second * 48_000 - 14_400)])
            let end = second * 48_000 + 48
            let after = Array(back[(end + 14_400)..<(end + 24_000)])
            let loss = rmsDecibels(after) - rmsDecibels(before)
            #expect(abs(loss) <= 0.1, "\(second) s: the carrier after the burst is \(loss) dB off")
        }
    }

    /// Silence and a mix of 300 ms have no gated block: the gain is 0 dB, no trial pass runs, and one
    /// file is written. The WAV equals the export with no target. An AAC or MP3 file is read back,
    /// and a nil true peak counts as under the ceiling, so it gets no retry.
    @Test(
        arguments: [[(20.0, -Double.infinity)], [(0.3, -23.0)]], [ExportFormat.wav(.bits24), .aac(.k128), .mp3(.k128)])
    func noMeasurementMeansNoGain(parts: [(Double, Double)], format: ExportFormat) throws {
        let channels = tone(parts.map { (seconds: $0.0, dBFS: $0.1) })
        let options = ExportOptions(format: format, layout: .stereo, rate: .session, loudness: .podcast)
        let target = try SearchedExportTests.export(channels, options, to: "target.out")

        let report = try #require(target.result.loudness)
        #expect(report.measured == nil && report.gain == .zero, "measured \(String(describing: report.measured))")
        #expect(target.trials == 0 && target.writes == 1, "\(target.steps)")
        guard case .wav = format else { return }
        let plain = try SearchedExportTests.export(
            channels, ExportOptions(format: format, layout: .stereo, rate: .session), to: "plain.wav")
        #expect(plain.result.loudness == nil)
        let same = try Data(contentsOf: target.url) == Data(contentsOf: plain.url)
        #expect(same, "the file with a target differs from the file with no target")
    }

    /// A constant 0.25 LSB of 16 bit, 1 s, stereo.
    static let quarterLSB = [[Float]](repeating: [Float](repeating: 0.25 / 32_768, count: 48_000), count: 2)

    /// TPDF dither keeps a level under 1 LSB: the mean of the integers is 0.25 LSB. With no
    /// dither the converter rounds each sample to 0 (probe D1).
    @Test func aWAV16HasTPDFDither() throws {
        let export = try SearchedExportTests.export(Self.quarterLSB, Self.options(nil, bits: .bits16))
        let back = try ExportTests.read(export.url)
        withExtendedLifetime(export.package) {}

        for channel in back.channels {
            let integers = channel.map { Int(($0 * 32_768).rounded()) }
            let mean = Double(integers.reduce(0, +)) / Double(integers.count)
            #expect(abs(mean - 0.25) <= 0.02, "the mean: \(mean) LSB, not 0.25")
            #expect(Set(integers).isSubset(of: [-1, 0, 1]), "values: \(Set(integers).sorted())")
        }
    }

    /// Mute and solo C6: the loudness pass meters the heard mix. t1 at -20 dBFS is muted, so
    /// the pass measures t2 at -30 dBFS alone (both together measure about -17.6 LUFS).
    @Test func theLoudnessPassMetersOnlyTheAudibleTracks() throws {
        let package = try ExportTests.package(tone([(20, -20)]))
        let quiet = tone([(20, -30)])
        try package.addFile("f2", channels: quiet)
        try package.addTrack("t2", layout: .stereo, clip: "c2", file: "f2", start: 0, offset: 0, length: 960_000)
        try package.session.setMuted(true, tracks: ["t1"])

        let url = package.folder.url.appending(path: "mix.wav")
        let source = try #require(ExportSource(range: 0..<960_000))
        let result = try exportMix(
            package.session, source: source, options: Self.options(.podcast), to: url, package: { package.url })

        expectLUFS(result.loudness?.measured, -30, "the measured loudness is t2 alone")
    }
}
