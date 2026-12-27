import CWhisper
import Foundation
import Testing

@testable import DirigibleAudio

/// The model files of `scripts/fetch-whisper-test-model.sh`. A slow test with no fixture fails.
enum WhisperFixture {
    static var folder: URL {
        let environment = ProcessInfo.processInfo.environment
        let cache =
            environment["XDG_CACHE_HOME"].map { URL(filePath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache")
        return cache.appending(path: "dirigible/whisper")
    }

    static var vad: URL { folder.appending(path: "ggml-silero-v6.2.0.bin") }

    static func model(_ model: WhisperModel) throws -> CheckedModel {
        try #require(
            model.checked(in: folder), "no checked \(model.fileName): run scripts/fetch-whisper-test-model.sh")
    }

    /// Pink noise (the filter of Paul Kellet) at `rms` dBFS RMS, from a seeded generator.
    static func pinkNoise(seconds: Int, rms: Double, seed: UInt64) -> [Float] {
        var random = SeededGenerator(seed: seed)
        var b = [Double](repeating: 0, count: 7)
        var out = [Double](repeating: 0, count: seconds * 16_000)
        for n in out.indices {
            let white = Double.random(in: -1...1, using: &random)
            b[0] = 0.99886 * b[0] + white * 0.0555179
            b[1] = 0.99332 * b[1] + white * 0.0750759
            b[2] = 0.96900 * b[2] + white * 0.1538520
            b[3] = 0.86650 * b[3] + white * 0.3104856
            b[4] = 0.55000 * b[4] + white * 0.5329522
            b[5] = -0.7616 * b[5] - white * 0.0168980
            out[n] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + white * 0.5362
            b[6] = white * 0.115926
        }
        let actual = (out.reduce(0) { $0 + $1 * $1 } / Double(out.count)).squareRoot()
        let gain = pow(10, rms / 20) / actual
        return out.map { Float($0 * gain) }
    }
}

struct WhisperEngineTests {
    @Test func aSecondCallStopsAtTheFlagOfTheJob() {
        let stop = StopFlag()
        stop.set()
        var stopsAtTheFlag: [Bool] = []
        _ = WhisperEngine.secondCall(
            0..<160, code: "es", params: WhisperEngine.callParams(stop: stop, progress: nil), stop: stop,
            call: { params, _, _ in
                stopsAtTheFlag.append(params.abort_callback?(params.abort_callback_user_data) ?? false)
                return 0
            }, words: { [] })
        #expect(stopsAtTheFlag == [true], "the second call has the abort callback of the job")
    }

    @Test func aSecondCallRunsOnItsRangeInTheFirstPassLanguage() {
        let stop = StopFlag()
        var calls: [(range: Range<Int>, language: WhisperLanguage)] = []
        _ = WhisperEngine.secondCall(
            1_655_200..<1_875_200, code: "es", params: WhisperEngine.callParams(stop: stop, progress: nil),
            stop: stop,
            call: { _, range, language in
                calls.append((range, language))
                return 0
            }, words: { [] })
        #expect(calls.map { $0.language } == [.code("es")], "the first-pass language, not a new detection")
        #expect(calls.map { $0.range } == [1_655_200..<1_875_200])
    }

    /// The push guard of the abort patch: with the flag set before `whisper_full`, the VAD stage
    /// stops at its first check. Without the patch, VAD runs over the whole piece first (about 10 s
    /// in the debug build for 120 s).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aStopFlagSetBeforeTheRunStopsWithinFiveSeconds() throws {
        let engine = try WhisperEngine(
            model: WhisperFixture.model(.tinyQ51), vad: WhisperFixture.vad, log: .disabled)
        let piece = WhisperFixture.pinkNoise(seconds: 120, rms: -40, seed: 120)
        let stop = StopFlag()
        stop.set()
        let start = ContinuousClock.now
        let outcome = try engine.transcribe(piece: piece, language: .automatic, stop: stop)
        let elapsed = ContinuousClock.now - start
        print("WhisperEngineTests push guard: stop to return \(elapsed)")
        #expect(outcome == .stopped)
        #expect(elapsed <= .seconds(5))
    }
}
