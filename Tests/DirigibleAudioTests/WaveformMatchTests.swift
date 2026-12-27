import Accelerate
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A zero-phase low-pass FIR at `cutoff` Hz (a Blackman windowed sinc of 129 taps) over `signal`.
func lowPass(_ signal: [Float], cutoff: Double, rate: Int) -> [Float] {
    let half = 64
    let taps = (-half...half).map { index -> Float in
        let x = Double(index)
        let sinc = index == 0 ? 2 * cutoff / Double(rate) : sin(2 * .pi * cutoff / Double(rate) * x) / (.pi * x)
        let phase = 2 * .pi * Double(index + half) / Double(2 * half)
        return Float(sinc * (0.42 - 0.5 * cos(phase) + 0.08 * cos(2 * phase)))
    }
    let padded = [Float](repeating: 0, count: half) + signal + [Float](repeating: 0, count: half)
    var out = [Float](repeating: 0, count: signal.count)
    vDSP_conv(padded, 1, taps, 1, &out, 1, vDSP_Length(signal.count), vDSP_Length(taps.count))
    return out
}

/// The C2 copy of `clip`: low-passed at 3.4 kHz, times 0.3.
func degraded(_ clip: [Float], rate: Int) -> [Float] {
    lowPass(clip, cutoff: 3400, rate: rate).map { 0.3 * $0 }
}

/// `waveformMatch` on readers of a clip and a reference, as the shared read feeds it: the 50 ms
/// window mean squares of the clip, and the reference through a `Decimator` in chunks of an odd size.
func match(
    clipLength: Int, referenceLength: Int, rate: Int,
    clip: (Range<Int>) -> [Float], reference: (Range<Int>) -> [Float]
) -> WaveformMatch {
    let window = LevelSeries.window(rate: rate).count
    var squares: [Float] = []
    for start in stride(from: 0, to: clipLength, by: window * 200) {
        let frames = clip(start..<min(start + window * 200, clipLength))
        for first in stride(from: 0, to: frames.count, by: window) {
            squares.append(vDSP.meanSquare(frames[first..<min(first + window, frames.count)]))
        }
    }
    var decimator = Decimator(factor: matchFactor(rate: rate))
    var reference2k: [Float] = []
    for start in stride(from: 0, to: referenceLength, by: 65_537) {
        let frames = reference(start..<min(start + 65_537, referenceLength))
        reference2k += frames.withUnsafeBufferPointer { decimator.feed($0) }
    }
    return waveformMatch(
        clipLength: clipLength, windowMeanSquares: squares, rate: rate, reference2k: reference2k,
        referenceLength: referenceLength, clipFrames: clip, referenceFrames: reference)
}

/// `match` on two arrays.
func match(_ clip: [Float], in reference: [Float], rate: Int) -> WaveformMatch {
    match(
        clipLength: clip.count, referenceLength: reference.count, rate: rate, clip: { Array(clip[$0]) },
        reference: { Array(reference[$0]) })
}

/// The C1 reference: another speech-like signal of `seconds`, with `copy` from frame `lag`.
func reference(seconds: Double, rate: Int, holding copy: [Float], at lag: Int) -> [Float] {
    var reference = SpeechLike(seconds: seconds, rate: rate, seed: 2).frames(0..<Int(seconds * Double(rate)))
    reference.replaceSubrange(lag..<lag + copy.count, with: copy)
    return reference
}

struct WaveformMatchTests {
    let rate = 48_000
    let clip = SpeechLike(seconds: 90, rate: 48_000, seed: 1).frames(0..<90 * 48_000)

    /// C8: a 20 min clip; the reference holds it from 30 s on, stretched by `ratio`. 100 ppm moves
    /// the first and the last excerpt centers at least 420 s apart, so at least 42 ms.
    @Test(arguments: [(1.0001, 1_920...5_760), (1.0, 0...0)])
    func aDriftingCopyReportsItsSpread(ratio: Double, spreads: ClosedRange<Int>) {
        let (length, lag) = (20 * 60 * rate, 30 * rate)
        let signal = SpeechLike(seconds: 20 * 60, rate: rate, seed: 7)
        let other = SpeechLike(seconds: 22 * 60, rate: rate, seed: 8)
        let referenceLength = lag + Int(Double(length) * ratio) + 30 * rate
        let result = match(
            clipLength: length, referenceLength: referenceLength, rate: rate, clip: { signal.frames($0) },
            reference: { range in
                var out = other.frames(range)
                signal.write(over: &out, of: range, lag: lag, ratio: ratio)
                return out
            })
        guard case .match(let found, _, .spread(let spread)) = result else { return #expect(Bool(false), "\(result)") }
        #expect(spreads.contains(spread.count), "spread \(spread.count) frames")
        #expect(abs(found - lag) <= Int(Double(length) * (ratio - 1)) + 48, "lag \(found)")
    }

    /// C8: the reference holds only the first third of the clip, so 1 of the 3 excerpts matches.
    @Test func oneMatchedExcerptOfThreeSaysSo() {
        let firstThird = Array(clip[0..<30 * rate])
        let result = match(
            clip, in: reference(seconds: 150, rate: rate, holding: firstThird, at: 1_788_000), rate: rate)
        guard case .match(let lag, _, let drift) = result else { return #expect(Bool(false), "\(result)") }
        #expect(lag == 1_788_000)
        #expect(drift == .onePartMatched, "\(drift)")
    }

    @Test func aSessionAt44100FindsTheExactLag() {
        let rate = 44_100
        #expect(matchFactor(rate: rate) == 22)
        let clip = SpeechLike(seconds: 90, rate: rate, seed: 1).frames(0..<90 * rate)
        let lag = 1_642_725
        let result = match(clip, in: reference(seconds: 150, rate: rate, holding: clip, at: lag), rate: rate)
        guard case .match(let found, _, _) = result else { return #expect(Bool(false), "\(result)") }
        #expect(found == lag)
    }

    /// C16b: zeros at the span edges, a 100 s run of zeros, and a passage at -80 dBFS.
    @Test func silenceInTheReferenceScoresZero() throws {
        var reference = reference(seconds: 340, rate: rate, holding: degraded(clip, rate: rate), at: 1_788_000)
        for range in [0..<30 * rate, 140 * rate..<240 * rate, 310 * rate..<340 * rate] {
            reference.replaceSubrange(range, with: repeatElement(0, count: range.count))
        }
        for frame in 240 * rate..<300 * rate { reference[frame] = 1.7e-4 * SpeechLike.noise(6, frame) }
        let result = match(clip, in: reference, rate: rate)
        guard case .match(let found, _, _) = result else { return #expect(Bool(false), "\(result)") }
        #expect(abs(found - 1_788_000) <= 48, "lag \(found)")

        var clipDecimator = Decimator(factor: 24)
        var referenceDecimator = Decimator(factor: 24)
        let excerpt = clip.withUnsafeBufferPointer { clipDecimator.feed($0) }
        let coarse = try #require(
            CoarseScores(
                reference: reference.withUnsafeBufferPointer { referenceDecimator.feed($0) },
                excerptLength: excerpt.count, separation: 100))
        _ = coarse.match(excerpt)
        let over = coarse.scores.filter { $0 > 1.00001 || !$0.isFinite }.count
        #expect(over == 0, "\(over) scores over 1")
        let zeroRun = coarse.scores.indices.contains(290_000) ? coarse.scores[290_000] : -1
        #expect(zeroRun == 0, "a lag in the zero run scores \(zeroRun)")
    }
}
