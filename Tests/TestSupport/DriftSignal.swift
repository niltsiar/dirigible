import Accelerate
import Foundation

/// The voice of the drift tests: a seeded syllable envelope, on for 150 to 400 ms and off for
/// 100 to 600 ms, over seeded sines from 100 to 3400 Hz (log-uniform). Each drawn on or off span
/// has its own 40 sines: one sine set for the whole signal correlates again at lags far from the
/// true lag, under the ratio of the 0076 match rule. A sample is a function of its time in seconds,
/// so a clip at a clock of 1 + m reads the signal at c x (1 + m) / rate with no resampler.
public struct DriftSignal: Sendable {
    private static let sines = 40
    /// The start of each drawn on or off span, in seconds. Span k plays sines 40k..<40(k + 1).
    private let carrier: [Double]
    private let frequencies: [Double]
    private let phases: [Double]
    /// The spans where the envelope is on, in seconds, by start.
    private var speech: [Range<Double>]

    public init(seed: UInt64, seconds: Double) {
        var random = SeededGenerator(seed: seed)
        var (speech, carrier, frequencies, phases) = ([Range<Double>](), [Double](), [Double](), [Double]())
        var time = 0.0
        while time < seconds {
            let on = Double.random(in: 0.150...0.400, using: &random)
            let off = Double.random(in: 0.100...0.600, using: &random)
            speech.append(time..<time + on)
            carrier += [time, time + on]
            for _ in 0..<2 * Self.sines {
                let position: Double = Double.random(in: 0..<1, using: &random)
                frequencies.append(100 * pow(34.0, position))
                phases.append(Double.random(in: 0..<(2 * .pi), using: &random))
            }
            time += on + off
        }
        (self.speech, self.carrier, self.frequencies, self.phases) = (speech, carrier, frequencies, phases)
    }

    /// Sets the envelope on (`speech` true) or off in `range` of seconds.
    public mutating func set(speech on: Bool, in range: Range<Double>) {
        var spans: [Range<Double>] = []
        for span in speech {
            if span.lowerBound < range.lowerBound {
                spans.append(span.lowerBound..<min(span.upperBound, range.lowerBound))
            }
            if span.upperBound > range.upperBound {
                spans.append(max(span.lowerBound, range.upperBound)..<span.upperBound)
            }
        }
        if on { spans.append(range) }
        speech = spans.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// True when the envelope is on at `time` seconds.
    public func speaks(at time: Double) -> Bool { speech.contains { $0.contains(time) } }

    /// `count` samples at the times `start + n x step` seconds. Only the frames where the envelope is
    /// on get sines.
    public func samples(start: Double, step: Double, count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        let end = start + Double(count) * step
        var part = 0
        for span in speech where span.upperBound > start && span.lowerBound < end {
            let on = frames(of: span, start: start, step: step, count: count)
            while part + 1 < carrier.count && carrier[part + 1] <= span.lowerBound { part += 1 }
            var next = part
            while next < carrier.count && carrier[next] < min(span.upperBound, end) {
                let upper = next + 1 < carrier.count ? min(carrier[next + 1], end) : end
                let carried = frames(of: carrier[next]..<upper, start: start, step: step, count: count)
                addSines(of: next, to: &out, in: carried.clamped(to: on), start: start, step: step)
                next += 1
            }
        }
        return out
    }

    /// The indices n of `count` samples whose time `start + n x step` is in `span`.
    private func frames(of span: Range<Double>, start: Double, step: Double, count: Int) -> Range<Int> {
        let low = min(count, max(0, Int(((span.lowerBound - start) / step).rounded(.up))))
        let high = min(count, Int(((span.upperBound - start) / step).rounded(.up)))
        return low..<max(low, high)
    }

    /// Adds the sines of carrier span `part` to `frames` of `out`.
    private func addSines(of part: Int, to out: inout [Float], in frames: Range<Int>, start: Double, step: Double) {
        let block = 4096
        var phase = [Float](repeating: 0, count: block)
        var amplitude: Float = 0.02
        let sines = part * Self.sines..<(part + 1) * Self.sines
        out.withUnsafeMutableBufferPointer { out in
            for first in stride(from: frames.lowerBound, to: frames.upperBound, by: block) {
                let n = min(block, frames.upperBound - first)
                let time = start + Double(first) * step
                for (frequency, offset) in zip(frequencies[sines], phases[sines]) {
                    let turn: Double = 2 * Double.pi
                    let radians: Double = turn * frequency * time + offset
                    var begin = Float(radians.truncatingRemainder(dividingBy: turn))
                    var increment = Float(turn * frequency * step)
                    vDSP_vramp(&begin, &increment, &phase, 1, vDSP_Length(n))
                    var length = Int32(n)
                    phase.withUnsafeMutableBufferPointer { vvsinf($0.baseAddress!, $0.baseAddress!, &length) }
                    let target = out.baseAddress! + first
                    vDSP_vsma(phase, 1, &amplitude, target, 1, target, 1, vDSP_Length(n))
                }
            }
        }
    }
}
