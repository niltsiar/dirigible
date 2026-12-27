import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Feeds stereo `channels` at 48 kHz to a new range meter in blocks of 48 000 frames.
func rangeMeasure(_ channels: [[Float]]) throws -> MixMeasure {
    var meter = RangeMeter(sampleRate: 48_000)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
    var start = 0
    while start < channels[0].count {
        let count = min(48_000, channels[0].count - start)
        for (index, samples) in channels.enumerated() {
            samples.withUnsafeBufferPointer {
                buffer.floatChannelData![index].update(from: $0.baseAddress! + start, count: count)
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        meter.feed(buffer)
        start += count
    }
    return meter.result()
}

/// A Tech 3342 loudness range case: 1 kHz stereo tone parts at per-channel peak levels, and the
/// hand value of probe P4 of run 2026-10-23-read-by-time.
struct RangeCase: Sendable, CustomStringConvertible {
    let name: String
    let parts: [(seconds: Double, dBFS: Double)]
    let expected: Double

    var description: String { name }

    /// EBU Tech 3342 Table 1 cases 1 to 4, and a case that tells P95 from P90 (P90 gives 2.79 LU).
    static let all = [
        RangeCase(name: "case 1", parts: [(20, -20), (20, -30)], expected: 10),
        RangeCase(name: "case 2", parts: [(20, -20), (20, -15)], expected: 5),
        RangeCase(name: "case 3", parts: [(20, -40), (20, -20)], expected: 20),
        RangeCase(name: "case 4", parts: [(20, -50), (20, -35), (20, -20), (20, -35), (20, -50)], expected: 15),
        RangeCase(name: "90 s at -30, then 10 s at -20", parts: [(90, -30), (10, -20)], expected: 10),
    ]
}

/// The range meter of `meter` (decision 0062, criteria C5 and C6): BS.1770 integrated loudness,
/// the Tech 3342 loudness range, max momentary, max short-term, true peak, and sample peak.
struct RangeMeterTests {
    /// The relative gate at -10 LU reads 1.33 LU for case 3.
    @Test(arguments: RangeCase.all)
    func loudnessRangeOfTheTech3342Cases(_ check: RangeCase) throws {
        let range = try rangeMeasure(tone(check.parts)).loudnessRange
        let near = range.map { abs($0 - check.expected) <= 0.05 } ?? false
        #expect(near, "\(check): read \(range.map { "\($0)" } ?? "nil") LU, not \(check.expected)")
    }

    /// Tech 3341 cases 1, 9, and 12, and case 19 for the peaks. In case 9 the largest 400 ms block
    /// reads -20, so a max short-term over the blocks fails.
    @Test func valuesOfTheTech3341Cases() throws {
        let case1 = try rangeMeasure(tone([(20, -23)]))
        expectLUFS(case1.integrated, -23, "I of case 1")
        expectLUFS(case1.maxMomentary, -23, "max M of case 1")
        expectLUFS(case1.maxShortTerm, -23, "max S of case 1")

        let case9 = try rangeMeasure(tone(Array(repeating: [(1.34, -20), (1.66, -30)], count: 5).flatMap { $0 }))
        expectLUFS(case9.maxShortTerm, -23, "max S of case 9")
        expectLUFS(case9.maxMomentary, -20, "max M of case 9")

        let case12 = try rangeMeasure(tone(Array(repeating: [(0.18, -20), (0.22, -30)], count: 25).flatMap { $0 }))
        expectLUFS(case12.maxMomentary, -23, "max M of case 12")

        let case19 = try #require(TruePeakCase.all.last)
        let peaks = try rangeMeasure(case19.signal(rate: 48_000))
        expectDBTP(peaks.truePeak, 3, "true peak of case 19")
        // The fs/4 samples at 45 degrees are 1.41 x sin(45 degrees): -0.03 dBFS.
        let samplePeak = peaks.samplePeak ?? .nan
        #expect(abs(samplePeak + 0.03) <= 0.01, "sample peak of case 19: \(samplePeak) dBFS")

        let fullScale = try rangeMeasure(tone([(1, 0)])).samplePeak
        #expect(fullScale == 0, "sample peak of a full-scale sine: \(fullScale.map { "\($0)" } ?? "nil") dBFS")
    }

    /// A mono track goes to both channels at unity: a -23 dBFS tone reads -23 LUFS, 3.0 LU over
    /// the one-channel value of -26.
    @Test func aMonoTrackReadsAsItsStereoMix() throws {
        let package = try MixPackage()
        try package.addFile("f1", channels: [tone([(20, -23)])[0]])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 960_000)
        let read = try measureMix(of: nil, in: package.session, package: package.url, range: 0..<960_000)
        expectLUFS(read.measure.integrated, -23, "a mono track")
    }
}
