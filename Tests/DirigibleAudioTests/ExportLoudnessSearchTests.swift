import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

private func lufs(_ value: Double) -> LUFS { LUFS(value: value) }
private func dB(_ value: Double) -> Gain { Gain(dB: value)! }

/// Run export-loudness: `LoudnessSearch` decides each step of an export with a loudness target.
/// These tests give it measurements and read the steps, so they need no audio file.
struct LoudnessSearchTests {
    typealias Step = LoudnessSearch.Step

    /// A file with no margin and no offset, and a read-back.
    static let plain = LoudnessSearch.Start(margin: 0, offset: 0, readsBack: true)

    /// A mix at -30 LUFS with a true peak of `peak` dBTP: the gain is +14 dB and, at the default
    /// peak of -20 dBTP, the limiter does nothing.
    static func quiet(
        _ start: LoudnessSearch.Start = plain, peak: Double = -20, limits: LoudnessSearch.Limits = .init()
    ) -> (LoudnessSearch, Step) {
        var search = LoudnessSearch(target: lufs(-16), start: start, limits: limits)
        let step = search.next(after: .mix(loudness: lufs(-30), truePeak: peak))
        return (search, step)
    }

    /// The steps that `search` gives while `response` answers each trial and write with the
    /// limited loudness for a gain and a ceiling, and `readBack` answers each read-back with the
    /// decoded loudness and true peak, given the loudness of the file that was written.
    static func run(
        _ search: inout LoudnessSearch, first: Step, response: (Double, Double) -> Double?,
        readBack: (Double?) -> (Double?, Double?)
    ) -> [Step] {
        var steps = [first]
        var limited: Double?
        while let step = steps.last, step != .done, steps.count < 100 {
            switch step {
            case .trial(let gain, let ceiling):
                steps.append(search.next(after: .trial(output: response(gain.dB, ceiling).map(lufs))))
            case .write(let gain, let ceiling):
                limited = response(gain.dB, ceiling)
                steps.append(search.next(after: .written(output: limited.map(lufs), truePeak: nil)))
            case .readBack:
                let (loudness, truePeak) = readBack(limited)
                steps.append(search.next(after: .readBack(loudness: loudness.map(lufs), truePeak: truePeak)))
            case .done: break
            }
        }
        return steps
    }

    static func gains(_ steps: [Step], trials: Bool) -> [Double] {
        steps.compactMap {
            switch $0 {
            case .trial(let gain, _): trials ? gain.dB : nil
            case .write(let gain, _): trials ? nil : gain.dB
            case .readBack, .done: nil
            }
        }
    }

    /// The limiter does nothing on the write: the file has a true peak of -2.8 dBTP under the
    /// ceiling of -2.5, and the encoder adds 1.85 dB, so the decode reads -0.95 dBTP. Each retry
    /// gives the encoder a peak at least 0.05 dB lower than the write before, so the file ends at
    /// or under -1.0 dBTP. The old rule (the ceiling lowered from the round ceiling) writes the same
    /// peak again and ends at -0.95 dBTP. A limiter that acts at the ceiling lowers the loudness by
    /// half of its excess.
    @Test func anIdleLimiterAndACodecOvershootEndUnderTheCeiling() {
        let start = LoudnessSearch.Start(margin: 1.5, offset: 0, readsBack: true)
        var (search, step) = Self.quiet(start, peak: -16.8)
        var peaks: [Double] = []
        var decoded = 0.0
        func limited(_ gain: Double, _ ceiling: Double) -> (peak: Double, loudness: Double) {
            let over = max(0, -16.8 + gain - ceiling)
            return (min(-16.8 + gain, ceiling), -16 - 0.5 * over)
        }

        while step != .done, search.writes <= 10 {
            switch step {
            case .trial(let gain, let ceiling):
                step = search.next(after: .trial(output: lufs(limited(gain.dB, ceiling).loudness)))
            case .write(let gain, let ceiling):
                let file = limited(gain.dB, ceiling)
                (decoded, peaks) = (file.peak + 1.85, peaks + [file.peak])
                step = search.next(after: .written(output: lufs(file.loudness), truePeak: file.peak))
            case .readBack:
                step = search.next(after: .readBack(loudness: lufs(-16), truePeak: decoded))
            case .done: break
            }
        }

        #expect(peaks.count >= 2, "the write true peaks: \(peaks)")
        for (before, after) in zip(peaks, peaks.dropFirst()) {
            #expect(after <= before - 0.05, "a retry wrote \(after) dBTP after \(before) dBTP")
        }
        #expect(decoded <= -1.0, "the file decodes at \(decoded) dBTP after \(search.writes) writes")
    }

    /// A decoded loudness 0.3 LU under the target, with a true peak under the ceiling, keeps the
    /// ceiling and moves the effective target by 0.3 LU. A miss of 0.15 LU ends the search. After
    /// a round that the trial cap stopped, a loudness miss also ends the search.
    @Test func aLoudnessOnlyMissMovesOnlyTheTarget() {
        var (search, _) = Self.quiet()
        _ = search.next(after: .written(output: lufs(-16), truePeak: nil))

        let retry = search.next(after: .readBack(loudness: lufs(-16.3), truePeak: -1.1))

        #expect(search.ceiling == -1, "the ceiling: \(search.ceiling)")
        #expect(abs(search.effectiveTarget.value - -15.7) <= 1e-9, "the effective target: \(search.effectiveTarget)")
        #expect(retry == .write(gain: dB(search.effectiveTarget.value + 30), ceiling: -1))
        _ = search.next(after: .written(output: lufs(-15.7), truePeak: nil))
        #expect(search.next(after: .readBack(loudness: lufs(-16.15), truePeak: -1.1)) == .done)
        #expect(abs(search.effectiveTarget.value - -15.55) <= 1e-9, "the effective target: \(search.effectiveTarget)")

        var capped = LoudnessSearch(target: lufs(-16), start: Self.plain, limits: .init(trialPasses: 1))
        _ = capped.next(after: .mix(loudness: lufs(-15.5), truePeak: 0.85))
        #expect(capped.next(after: .trial(output: lufs(-17))) == .write(gain: dB(-0.5), ceiling: -1))
        #expect(capped.next(after: .written(output: lufs(-17), truePeak: nil)) == .readBack)
        #expect(capped.next(after: .readBack(loudness: lufs(-17), truePeak: -1.5)) == .done)
    }
}

/// Run export-loudness: `exportMix` with a loudness target reaches the target after the limiter.
struct SearchedExportTests {
    /// "train": a 20 s 1 kHz carrier at -20 dBFS with a 2 ms fs/4 burst at 45 degrees and 1.0 FFS
    /// every 250 ms from 0.5 s, the same in both channels. The limiter takes 1.07 LU of its loudness
    /// when one gain reaches the target (probe P5).
    static func train(seconds: Int = 20, rate: Int = 48_000) -> [[Float]] {
        var samples = tone([(Double(seconds), -20)], rate: rate)[0]
        let length = rate * 2 / 1000
        for start in stride(from: rate / 2, to: samples.count - length, by: rate / 4) {
            for index in 0..<length { samples[start + index] += Float(sin(.pi / 2 * Double(index) + .pi / 4)) }
        }
        return [samples, samples]
    }

    /// What an export gave: the files, and the steps of the search.
    struct Run {
        var url: URL
        var result: ExportResult
        /// Keeps the folder of the files until the test ends.
        var package: MixPackage
        var steps: [LoudnessSearch.Step]
        var packageCalls: Int

        var trials: Int { steps.filter { if case .trial = $0 { true } else { false } }.count }
        var writes: Int { steps.filter { if case .write = $0 { true } else { false } }.count }
        var readBacks: Int { steps.filter { $0 == .readBack }.count }
    }

    /// Exports all of `channels` with the target. `isCancelled` and `progress` are the hooks of the
    /// export, and `tuning` sets the caps and the start margin.
    static func export(
        _ channels: [[Float]], _ options: ExportOptions, to name: String = "mix.wav",
        tuning: ExportTuning = .init(), chunk: Int = 48_000, progress: (Double) -> Void = { _ in },
        isCancelled: () -> Bool = { false }
    ) throws -> Run {
        let package = try ExportTests.package(channels)
        let url = package.folder.url.appending(path: name)
        let source = try #require(ExportSource(range: 0..<Frames(channels[0].count)))
        var (steps, calls) = ([LoudnessSearch.Step](), 0)
        var tuning = tuning
        let observe = tuning.onStep
        tuning.onStep = {
            steps.append($0)
            observe?($0)
        }
        let result = try exportMix(
            package.session, source: source, options: options, to: url,
            package: {
                calls += 1
                return package.url
            }, progress: progress, isCancelled: isCancelled, chunk: chunk, tuning: tuning)
        return Run(url: url, result: result, package: package, steps: steps, packageCalls: calls)
    }

    @Test(arguments: [(ChannelLayout.stereo, -16.0), (.mono, -19.0)])
    func aPeakyMixReachesTheTargetAfterTheLimiter(layout: ChannelLayout, target: Double) throws {
        let export = try Self.export(Self.train(), ExportLoudnessTests.options(.podcast, layout))

        let back = try ExportTests.read(export.url).channels
        expectLUFS(try measure(back).integrated, target, "the read-back")
        let peak = try #require(try truePeak(back))
        #expect(peak <= -1.0, "the read-back true peak: \(peak) dBTP")
        let report = try #require(export.result.loudness)
        expectLUFS(report.output, target, tolerance: 0.05, "the report output")
        #expect(
            abs((report.truePeak ?? .nan) - peak) <= 0.05,
            "the report true peak: \(String(describing: report.truePeak))")
    }

    /// The cancel at the 25th check is in the first trial pass (pass 1 has 20 checks).
    @Test func aCancelInATrialPassLeavesNothing() throws {
        var (checks, steps) = (0, [LoudnessSearch.Step]())
        let package = try ExportTests.package(Self.train())
        let source = try #require(ExportSource(range: 0..<960_000))
        var tuning = ExportTuning()
        tuning.onStep = { steps.append($0) }

        #expect(throws: ExportError.cancelled) {
            try exportMix(
                package.session, source: source, options: ExportLoudnessTests.options(.podcast),
                to: package.folder.url.appending(path: "mix.wav"), package: { package.url },
                isCancelled: {
                    checks += 1
                    return checks == 25
                }, tuning: tuning)
        }

        let trial = steps.contains { if case .trial = $0 { true } else { false } }
        #expect(trial && steps.count == 1, "the cancel was not in a trial pass: \(steps)")
        try MP3ExportTests.expectNoOutput(package)
    }

    /// A 48 kHz session exports to 44.1 kHz: the converter can raise the true peak (0.3 dB in 0032),
    /// so the file is read back.
    @Test func anExportAtAnotherRateKeepsTheCeiling() throws {
        let options = ExportOptions(format: .wav(.bits24), layout: .stereo, rate: .hz44100, loudness: .podcast)

        let export = try Self.export(Self.train(), options)

        let back = try ExportTests.read(export.url)
        let peak = try #require(try truePeak(back.channels))
        #expect(back.rate == 44_100)
        #expect(peak <= -1.0, "the read-back true peak: \(peak) dBTP")
        expectLUFS(try measure(back.channels, rate: 44_100).integrated, -16, tolerance: 0.2, "the read-back")
    }
}
