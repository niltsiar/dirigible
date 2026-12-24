import DirigibleCore
import Foundation

/// The sections of a track EQ (decision 0083 D2): the RBJ cookbook high-pass, peaking, and shelf
/// sections in Double at the session rate, in fixed slots. A band at 0 dB, an off high-pass, a band
/// at or over 0.45 x the rate, each band of a bypassed EQ, and each band at a rate under `lowestRate`
/// make no section. The track stage plays the impulse response cut at L, the record monitor runs the
/// sections, and the curve of the app reads their magnitude, so the three come from this one design.
struct EQSections: Sendable {
    /// One biquad, normalized by a0: y(n) = b0 x(n) + b1 x(n-1) + b2 x(n-2) - a1 y(n-1) - a2 y(n-2).
    struct Section: Hashable, Sendable {
        let b0, b1, b2, a1, a2: Double
    }

    private enum Shape {
        case highPass, lowShelf, highShelf
        case peak(q: Double)
    }

    /// The largest sum of the absolute taps that the cut leaves out.
    static let tailLimit = 1e-5
    /// The lowest session rate with a section, in Hz. At 1,000 Hz two bands ring past the match context.
    static let lowestRate = 2_000

    let sampleRate: Int
    /// The section of each slot, in the order high-pass, low, mid, high; nil for a slot with no section.
    let slots: [Section?]

    init(_ eq: TrackEQ, sampleRate: Int) {
        self.sampleRate = sampleRate
        guard !eq.isBypassed, sampleRate >= Self.lowestRate else {
            slots = [nil, nil, nil, nil]
            return
        }
        let rate = Double(sampleRate)
        func section(_ shape: Shape, _ hertz: Int, _ gain: TrackEQ.Gain) -> Section? {
            guard Double(hertz) < 0.45 * rate else { return nil }
            return Self.design(shape, hertz: Double(hertz), decibels: gain.decibels, rate: rate)
        }
        func band(_ value: TrackEQ.Band, shelf: Shape) -> Section? {
            guard value.gain != .zero else { return nil }
            switch value.shape {
            case .shelf: return section(shelf, value.hertz, value.gain)
            case .peak(let q): return section(.peak(q: q.value), value.hertz, value.gain)
            }
        }
        slots = [
            eq.highPass.flatMap { section(.highPass, $0.hertz, .zero) },
            band(eq.low, shelf: .lowShelf),
            eq.mid.gain == .zero ? nil : section(.peak(q: eq.mid.q.value), eq.mid.hertz, eq.mid.gain),
            band(eq.high, shelf: .highShelf),
        ]
    }

    /// The magnitude in dB of the sections at `frequency`.
    func response(at frequency: Double) -> Double {
        let w = 2 * Double.pi * frequency / Double(sampleRate)
        let (cosine, sine, doubleCosine, doubleSine) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
        var decibels = 0.0
        for case let section? in slots {
            let numeratorReal = section.b0 + section.b1 * cosine + section.b2 * doubleCosine
            let numeratorImaginary = section.b1 * sine + section.b2 * doubleSine
            let denominatorReal = 1 + section.a1 * cosine + section.a2 * doubleCosine
            let denominatorImaginary = section.a1 * sine + section.a2 * doubleSine
            let numerator = numeratorReal * numeratorReal + numeratorImaginary * numeratorImaginary
            let denominator = denominatorReal * denominatorReal + denominatorImaginary * denominatorImaginary
            decibels += 10 * log10(numerator / denominator)
        }
        return decibels
    }

    /// The impulse response h of the sections, cut at L: the smallest L with the sum of |h(k)| for
    /// k >= L at `tailLimit` or less, over the first 2 x `context` frames of h. `context` is the
    /// match context C of the rate. The D1 ranges keep L at or under it from `lowestRate` on, so a
    /// longer L stops the program before the stage writes past its scratch.
    func impulseResponse(context: Int) -> [Double] {
        var response = [Double](repeating: 0, count: 2 * context)
        response[0] = 1
        for case let section? in slots {
            var (first, second) = (0.0, 0.0)
            for index in response.indices {
                let input = response[index]
                let output = section.b0 * input + first
                first = section.b1 * input - section.a1 * output + second
                second = section.b2 * input - section.a2 * output
                response[index] = output
            }
        }
        var (length, tail) = (response.count, 0.0)
        while length > 0, tail + abs(response[length - 1]) <= Self.tailLimit {
            tail += abs(response[length - 1])
            length -= 1
        }
        precondition(length <= context, "an EQ rings for \(length) frames, over the context of \(context)")
        return Array(response[..<length])
    }

    /// The RBJ cookbook section (W3C Note 2021) of `shape`, normalized by a0. The high-pass has
    /// Q 1 / sqrt(2), a Butterworth section; a shelf has slope S = 1, so its alpha is sin(w0) / sqrt(2).
    private static func design(_ shape: Shape, hertz: Double, decibels: Double, rate: Double) -> Section {
        let w0 = 2 * Double.pi * hertz / rate
        let (cosine, sine) = (cos(w0), sin(w0))
        let a = pow(10, decibels / 40)
        /// The section of numerator `b` and denominator `d`, divided by d0.
        func section(_ b: (Double, Double, Double), _ d: (Double, Double, Double)) -> Section {
            Section(b0: b.0 / d.0, b1: b.1 / d.0, b2: b.2 / d.0, a1: d.1 / d.0, a2: d.2 / d.0)
        }
        switch shape {
        case .highPass:
            let alpha = sine / 2.squareRoot()
            return section(((1 + cosine) / 2, -(1 + cosine), (1 + cosine) / 2), (1 + alpha, -2 * cosine, 1 - alpha))
        case .peak(let q):
            let alpha = sine / (2 * q)
            return section((1 + alpha * a, -2 * cosine, 1 - alpha * a), (1 + alpha / a, -2 * cosine, 1 - alpha / a))
        // In the shelves, p is A + 1, m is A - 1, c is cos(w0), and root is 2 sqrt(A) alpha.
        case .lowShelf:
            let root = (2 * a).squareRoot() * sine
            let (p, m, c) = (a + 1, a - 1, cosine)
            let b = (a * (p - m * c + root), 2 * a * (m - p * c), a * (p - m * c - root))
            return section(b, (p + m * c + root, -2 * (m + p * c), p + m * c - root))
        case .highShelf:
            let root = (2 * a).squareRoot() * sine
            let (p, m, c) = (a + 1, a - 1, cosine)
            let b = (a * (p + m * c + root), -2 * a * (m + p * c), a * (p + m * c - root))
            return section(b, (p - m * c + root, 2 * (m - p * c), p - m * c - root))
        }
    }
}

/// The curve that the app draws for a track (decision 0083 D2): the magnitude of the EQ sections
/// plus the gain of the match, so the app has no filter math of its own.
public enum TrackCurve {
    /// The gain in dB of the stages of `track` at each of `frequencies`: the EQ, plus the match at
    /// its amount when the track has a match that is not bypassed.
    public static func decibels(of track: Track, at frequencies: [Double], sampleRate: Int) -> [Double] {
        let sections = EQSections(track.eq, sampleRate: sampleRate)
        let match = track.match?.playedGains
        return frequencies.map { frequency in
            let eq = sections.response(at: frequency)
            guard let match else { return eq }
            return eq + MatchFilter.gain(at: frequency, of: match, sampleRate: sampleRate)
        }
    }
}
