import Accelerate
import DirigibleCore
import Foundation

extension CompressorDetector {
    /// The values that a run reads (decisions 0084 D2 and 0088 D3), made off the IO thread from a
    /// curve, a noise gate, and a rate. A detector has a compressor part, a noise gate part, or both.
    struct Parameters: Sendable {
        /// The values of the compressor part. The release step of a grid frame is the release map of
        /// one frame applied `grid` times.
        struct Compressor: Sendable {
            let threshold: Float
            /// 1 - 1 / ratio.
            let slope: Float
            let knee: Float
            /// The release step of a grid frame: e = max(h, `release` e - `step`).
            let release: Float
            let step: Float
            /// The smallest box sum at the knee start, threshold - knee / 2: a smaller sum gives no reduction.
            let kneeSum: Int64
        }

        /// The frames of the RMS box and of the compressor hold: 10 ms.
        let box: Int
        /// The grid values in the compressor hold.
        let holdCount: Int
        let compressor: Compressor?
        let noiseGate: NoiseGateParameters?
        /// The makeup of the compressor, 0 dB with no compressor.
        let makeup: Float
        /// The factor from a box sum to a mean power.
        let sumScale: Double
        /// ln(10) / 20: the factor from dB to the exponent of `vvexpf`.
        let exponentScale: Float
        /// The gain at e = 0 and e_g = 0: the makeup gain, exactly 1 with no compressor.
        let unity: Float

        /// A compressor with no noise gate.
        init(curve: TrackCompressor.Curve, sampleRate: Int) {
            self.init(compressor: curve, noiseGate: nil, sampleRate: sampleRate)
        }

        /// Nil when the track has no compressor and no noise gate. `noiseGate` is the threshold in
        /// dBFS and the range in dB, at most `cap`.
        init?(curve: TrackCompressor.Curve?, noiseGate: (threshold: Double, range: Double)?, sampleRate: Int) {
            guard curve != nil || noiseGate != nil else { return nil }
            self.init(compressor: curve, noiseGate: noiseGate, sampleRate: sampleRate)
        }

        private init(
            compressor curve: TrackCompressor.Curve?, noiseGate gate: (threshold: Double, range: Double)?,
            sampleRate: Int
        ) {
            let box = sampleRate / 100
            self.box = box
            holdCount = (box - 1) / grid + 1
            compressor = curve.map { curve in
                let (release, step) = CompressorDetector.releaseMap(
                    tau: CompressorDetector.tau, frames: grid, sampleRate: sampleRate)
                let kneeStart = curve.threshold - curve.knee / 2
                return Compressor(
                    threshold: Float(curve.threshold), slope: Float(1 - 1 / curve.ratio), knee: Float(curve.knee),
                    release: release, step: step,
                    kneeSum: Int64((pow(10, kneeStart / 10) * Double(box) * CompressorDetector.fixedOne).rounded(.up)))
            }
            noiseGate = gate.map {
                NoiseGateParameters(threshold: $0.threshold, range: $0.range, sampleRate: sampleRate)
            }
            makeup = Float(curve?.makeup ?? 0)
            sumScale = 1 / (Double(box) * CompressorDetector.fixedOne)
            exponentScale = Float(log(10.0) / 20)
            unity = curve == nil ? 1 : Self.gain(decibels: makeup, exponentScale)
        }

        /// The gain of `decibels` dB with the `vvexpf` of the run.
        private static func gain(decibels: Float, _ exponentScale: Float) -> Float {
            var exponent = decibels * exponentScale
            var gain: Float = 0
            var one: Int32 = 1
            vvexpf(&gain, &exponent, &one)
            return gain
        }
    }

    /// The release time constant, in seconds.
    static let tau = 0.050
    /// The depth in dB under which the release falls at a constant rate.
    static let crossover = 3.0
    /// The hold and the release time constant of the noise gate, in seconds (decision 0088 D2).
    static let gateHold = 0.050
    static let gateTau = 0.030

    /// The memory M + G of the detector at a rate (decision 0084 D2): the box and the hold, the
    /// frames of the release map of one frame from the cap to 0 dB in the Float operations of the
    /// run, 64 frames of slack, and the grid.
    static func memory(sampleRate: Int) -> Int {
        2 * (sampleRate / 100) - 2 + releaseFrames(from: cap, tau: tau, sampleRate: sampleRate) + 64 + grid
    }

    /// The memory M_g of the noise gate (decision 0088 D4): the box and the 50 ms hold, the frames
    /// of the release map of one frame from the largest range to 0 dB, 64 frames of slack, and the grid.
    static func gateMemory(sampleRate: Int) -> Int {
        sampleRate / 100 + Int((gateHold * Double(sampleRate)).rounded()) - 2
            + releaseFrames(from: Float(NoiseGate.ranges.upperBound), tau: gateTau, sampleRate: sampleRate) + 64 + grid
    }

    /// The grid values in the noise gate hold of 50 ms.
    static func gateHoldCount(sampleRate: Int) -> Int {
        (Int((gateHold * Double(sampleRate)).rounded()) - 1) / grid + 1
    }

    /// The release map of `frames` frames at the time constant `tau`: e = max(h, `release` e - `step`),
    /// with the step 3 (1 - `release`) dB, so the release reaches 0 dB in a finite count of frames.
    static func releaseMap(tau: Double, frames: Int, sampleRate: Int) -> (release: Float, step: Float) {
        let decay = exp(-Double(frames) / (tau * Double(sampleRate)))
        return (Float(decay), Float(crossover * (1 - decay)))
    }

    /// The frames of the release map of one frame from `cap` to 0 dB, in the Float operations of a run.
    static func releaseFrames(from cap: Float, tau: Double, sampleRate: Int) -> Int {
        let (release, step) = releaseMap(tau: tau, frames: 1, sampleRate: sampleRate)
        var (level, frames) = (cap, 0)
        while level > 0 {
            level = level * release - step
            frames += 1
        }
        return frames
    }
}

extension NoiseGateParameters {
    /// A downward expander of ratio 1:4 at `threshold` dBFS, with a cut of at most `range` dB, for a rate.
    init(threshold: Double, range: Double, sampleRate: Int) {
        precondition(range > 0 && range <= Double(CompressorDetector.cap), "A noise gate range is from 0 to the cap")
        let box = Double(sampleRate / 100)
        self.threshold = Float(threshold)
        self.range = Float(range)
        let floor = threshold - range / Double(Self.slope)
        thresholdSum = Int64((pow(10, threshold / 10) * box * CompressorDetector.fixedOne).rounded(.up))
        floorSum = Int64((pow(10, floor / 10) * box * CompressorDetector.fixedOne).rounded(.up))
        holdCount = CompressorDetector.gateHoldCount(sampleRate: sampleRate)
        (release, step) = CompressorDetector.releaseMap(
            tau: CompressorDetector.gateTau, frames: CompressorDetector.grid, sampleRate: sampleRate)
    }
}
