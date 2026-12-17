import Accelerate
import Foundation

extension DeEssDetector {
    /// The coefficients of one RBJ section at Q 0.70711, in transposed direct form II.
    struct Section: Equatable, Sendable {
        let b0: Double
        let b1: Double
        let b2: Double
        let a1: Double
        let a2: Double

        init(hertz: Int, sampleRate: Int, high: Bool) {
            let omega = 2 * Double.pi * Double(hertz) / Double(sampleRate)
            let (alpha, cosine) = (sin(omega) / (2 * 0.70711), cos(omega))
            let a0 = 1 + alpha
            (b0, b1) = high ? ((1 + cosine) / 2 / a0, -(1 + cosine) / a0) : ((1 - cosine) / 2 / a0, (1 - cosine) / a0)
            (b2, a1, a2) = (b0, -2 * cosine / a0, (1 - alpha) / a0)
        }

        /// The first `count` values of the impulse response of `sections` sections in series. A
        /// state value under `ListenEQ.flushLimit` becomes 0: else the ring stays in Double
        /// subnormals to the end, and each step costs many times a normal one.
        func impulseResponse(sections: Int, count: Int) -> [Double] {
            var values = [Double](repeating: 0, count: count)
            values[0] = 1
            for _ in 0..<sections {
                var (s1, s2) = (0.0, 0.0)
                for index in 0..<count {
                    let x = values[index]
                    let y = b0 * x + s1
                    s1 = b1 * x - a1 * y + s2
                    s2 = b2 * x - a2 * y
                    if s1.magnitude < ListenEQ.flushLimit { s1 = 0 }
                    if s2.magnitude < ListenEQ.flushLimit { s2 = 0 }
                    values[index] = y
                }
            }
            return values
        }
    }

    /// The values that a run reads (decision 0086), made off the IO thread from a corner, a largest
    /// cut, and a rate.
    struct Parameters: Sendable {
        /// The frames of the two level boxes: 10 ms.
        let box: Int
        let high: Section
        let low: Section
        /// The largest cut D in dB, and D / 10: the cut for each dB of the ratio over the knee.
        let decibels: Float
        let slope: Float
        /// The release step of a grid frame: e = max(c, `release` e - `step`).
        let release: Float
        let step: Float
        /// The smallest full box sum at -100 dBFS: a smaller sum gives no cut.
        let gateSum: Int64
        /// ln(10) / 20: the factor from dB to the exponent of `vvexpf`.
        let exponentScale: Float
        /// K: after K input frames of exactly 0, each output frame is at most 1e-9 x the largest
        /// input magnitude.
        let ending: Int

        /// No design for a corner over `cornerLimit(rate:)`.
        init?(hertz: Int, decibels: Int, sampleRate: Int) {
            guard hertz <= cornerLimit(rate: sampleRate) else { return nil }
            box = sampleRate / 100
            high = Section(hertz: hertz, sampleRate: sampleRate, high: true)
            low = Section(hertz: hertz, sampleRate: sampleRate, high: false)
            self.decibels = Float(decibels)
            slope = Float(decibels) / 10
            (release, step) = CompressorDetector.releaseMap(
                tau: DeEssDetector.tau, frames: grid, sampleRate: sampleRate)
            gateSum = Int64((1e-10 * Double(box) * CompressorDetector.fixedOne).rounded(.up))
            exponentScale = Float(log(10.0) / 20)
            ending = DeEssDetector.ending(high: high, low: low)
        }
    }

    /// The release time constant, in seconds.
    static let tau = 0.005
    /// The corner of the longest ring of the split: the lowest corner of a de-ess.
    static let lowestCorner = 2_000

    /// M_d at a rate: the box, the frames of the release map of one frame from the cap to 0 dB in
    /// the Float operations of a run, the split settle time S, and the grid. 0 at a rate whose
    /// `cornerLimit(rate:)` is under the lowest corner: it has no de-ess, and the split design of the
    /// lowest corner is not stable there.
    static func memory(sampleRate: Int) -> Int {
        guard cornerLimit(rate: sampleRate) >= lowestCorner else { return 0 }
        return sampleRate / 100 + CompressorDetector.releaseFrames(from: cap, tau: tau, sampleRate: sampleRate)
            + settle(sampleRate: sampleRate) + grid
    }

    /// S: the smallest frame count with the impulse tail sum of the first high-pass at the lowest
    /// corner at 2^-53 or less, so a cold start of the split differs from a warm one by less than the
    /// Double rounding of a full-scale state.
    static func settle(sampleRate: Int) -> Int {
        let section = Section(hertz: lowestCorner, sampleRate: sampleRate, high: true)
        let response = section.impulseResponse(sections: 1, count: 1 << 16)
        var tail = 0.0
        for index in response.indices.reversed() {
            tail += abs(response[index])
            if tail > 0x1p-53 { return index + 1 }
        }
        return 0
    }

    /// K: the smallest frame count with the tail sum of |h| of the low band plus that of the high
    /// band at 1e-9 or less.
    static func ending(high: Section, low: Section) -> Int {
        let count = 1 << 15
        let (highs, lows) = (
            high.impulseResponse(sections: 2, count: count), low.impulseResponse(sections: 2, count: count)
        )
        var tail = 0.0
        for index in (0..<count).reversed() {
            tail += abs(highs[index]) + abs(lows[index])
            if tail > 1e-9 { return index + 1 }
        }
        return 0
    }
}
