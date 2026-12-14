import Accelerate
import DirigibleCore
import Foundation

extension CompressorDetector {
    /// The values that a run reads (decision 0084 D2), made off the IO thread from a curve and a
    /// rate. The release step of a grid frame is the release map of one frame applied `grid` times.
    struct Parameters: Sendable {
        /// The frames of the RMS box and of the hold: 10 ms.
        let box: Int
        /// The grid values in the hold.
        let holdCount: Int
        let threshold: Float
        /// 1 - 1 / ratio.
        let slope: Float
        let knee: Float
        let makeup: Float
        /// The release step of a grid frame: e = max(h, `release` e - `step`).
        let release: Float
        let step: Float
        /// The smallest box sum at the knee start, threshold - knee / 2: a smaller sum gives no reduction.
        let kneeSum: Int64
        /// The factor from a box sum to a mean power.
        let sumScale: Double
        /// ln(10) / 20: the factor from dB to the exponent of `vvexpf`.
        let exponentScale: Float
        /// The gain at e = 0: the makeup gain.
        let unity: Float

        init(curve: TrackCompressor.Curve, sampleRate: Int) {
            box = sampleRate / 100
            holdCount = (box - 1) / grid + 1
            threshold = Float(curve.threshold)
            slope = Float(1 - 1 / curve.ratio)
            knee = Float(curve.knee)
            makeup = Float(curve.makeup)
            let decay = exp(-Double(grid) / (CompressorDetector.tau * Double(sampleRate)))
            release = Float(decay)
            step = Float(CompressorDetector.crossover * (1 - decay))
            let kneeStart = curve.threshold - curve.knee / 2
            kneeSum = Int64((pow(10, kneeStart / 10) * Double(box) * CompressorDetector.fixedOne).rounded(.up))
            sumScale = 1 / (Double(box) * CompressorDetector.fixedOne)
            exponentScale = Float(log(10.0) / 20)
            var exponent = makeup * exponentScale
            var gain: Float = 0
            var one: Int32 = 1
            vvexpf(&gain, &exponent, &one)
            unity = gain
        }
    }

    /// The release time constant, in seconds.
    static let tau = 0.050
    /// The depth in dB under which the release falls at a constant rate.
    static let crossover = 3.0

    /// The memory M + G of the detector at a rate (decision 0084 D2): the box and the hold, the
    /// frames of the release map of one frame from the cap to 0 dB in the Float operations of the
    /// run, 64 frames of slack, and the grid.
    static func memory(sampleRate: Int) -> Int {
        let box = sampleRate / 100
        let decay = exp(-1 / (tau * Double(sampleRate)))
        let (release, step) = (Float(decay), Float(crossover * (1 - decay)))
        var (level, frames) = (cap, 0)
        while level > 0 {
            level = level * release - step
            frames += 1
        }
        return 2 * box - 2 + frames + 64 + grid
    }
}
