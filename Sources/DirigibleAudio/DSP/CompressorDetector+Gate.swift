import Accelerate
import Foundation

/// The values of the noise gate part of a detector (decision 0088 D2), made off the IO thread.
struct NoiseGateParameters: Sendable {
    /// The ratio 1:4 gives a cut of 3 dB for each dB under the threshold.
    static let slope: Float = 3
    let threshold: Float
    /// The largest cut in dB.
    let range: Float
    /// The smallest box sum at the threshold: a sum at or over it gives no cut.
    let thresholdSum: Int64
    /// The smallest box sum at threshold - range / 3: a smaller sum gives the full range.
    let floorSum: Int64
    /// The grid values in the hold of 50 ms.
    let holdCount: Int
    /// The release step of a grid frame: o = min(max(held, `release` o - `step`), range).
    let release: Float
    let step: Float
}

extension CompressorDetector {
    /// The noise gate on `frames` grid frames whose box sums are `sums[0]`, `sums[stride]`, and on:
    /// the target opening, the hold, and the release of each, into `state.opening`, and the cut e_g
    /// of each added to `s.levels`. Returns the largest e_g and the power of the largest box sum, 0
    /// for none. The min of the range keeps e_g in [0, range] when the hold ring holds openings of a
    /// larger range (decision 0088 D2).
    static func gateStep(
        _ sums: UnsafePointer<Int64>, stride: Int, frames: Int, _ g: NoiseGateParameters, _ p: Parameters,
        _ s: Scratch, _ state: inout State
    ) -> (cut: Float, level: Float) {
        let keep = g.holdCount - 1
        let current = s.openings + keep
        var (logged, largestSum) = (0, Int64(0))
        for k in 0..<frames {
            let boxSum = sums[k * stride]
            largestSum = max(largestSum, boxSum)
            if boxSum >= g.thresholdSum {
                current[k] = g.range
            } else if boxSum < g.floorSum {
                current[k] = 0
            } else {
                s.picked[logged] = Int32(k)
                s.work[logged] = Float(Double(boxSum) * p.sumScale)
                logged += 1
            }
        }
        if logged > 0 {
            var length = Int32(logged)
            vvlog10f(s.result, s.work, &length)
            for m in 0..<logged {
                let cut = (g.threshold - 10 * s.result[m]) * NoiseGateParameters.slope
                current[Int(s.picked[m])] = g.range - max(0, min(g.range, cut))
            }
        }
        guard frames > 0 else { return (0, 0) }
        slidingMax(s.openings, into: s.held, frames: frames, window: g.holdCount)
        memmove(s.openings, s.openings + frames, keep * MemoryLayout<Float>.stride)
        var (opening, largest) = (state.opening, Float(0))
        for k in 0..<frames {
            let released = opening * g.release - g.step
            let held = s.held[k]
            opening = min(held >= released ? held : released, g.range)
            let cut = g.range - opening
            s.levels[k] += cut
            largest = max(largest, cut)
        }
        state.opening = opening
        return (largest, Float(Double(largestSum) * p.sumScale))
    }

    /// The dB of a level of `Largest`; nil for 0, digital silence. Never on the IO thread.
    static func decibels(ofLevel level: Float) -> Float? { level > 0 ? 10 * log10(level) : nil }
}
