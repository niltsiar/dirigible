import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The section shapes of the cookbook oracle. The oracle and `Spec` also serve `MixReaderEQTests`.
enum Shape {
    case highPass, lowShelf, highShelf
    case peak(Double)
}

/// The section of the RBJ Audio EQ Cookbook (W3C Note 2021) at `hertz` and `gain` dB, as
/// [b0, b1, b2, a1, a2] over a0, in Double. A shelf has slope S = 1, and the high-pass Q 1 / sqrt(2).
func cookbook(_ shape: Shape, _ hertz: Int, _ gain: Double, rate: Int) -> [Double] {
    let a = pow(10, gain / 40)
    let w0 = 2 * Double.pi * Double(hertz) / Double(rate)
    let (c, s) = (cos(w0), sin(w0))
    let slope = 1.0
    let shelfAlpha = s / 2 * ((a + 1 / a) * (1 / slope - 1) + 2).squareRoot()
    let b: [Double]
    let d: [Double]
    switch shape {
    case .highPass:
        let alpha = s / (2 / 2.squareRoot())
        b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]
        d = [1 + alpha, -2 * c, 1 - alpha]
    case .peak(let q):
        let alpha = s / (2 * q)
        b = [1 + alpha * a, -2 * c, 1 - alpha * a]
        d = [1 + alpha / a, -2 * c, 1 - alpha / a]
    case .lowShelf:
        let r = 2 * a.squareRoot() * shelfAlpha
        b = [a * ((a + 1) - (a - 1) * c + r), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - r)]
        d = [(a + 1) + (a - 1) * c + r, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - r]
    case .highShelf:
        let r = 2 * a.squareRoot() * shelfAlpha
        b = [a * ((a + 1) + (a - 1) * c + r), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - r)]
        d = [(a + 1) - (a - 1) * c + r, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - r]
    }
    return [b[0] / d[0], b[1] / d[0], b[2] / d[0], d[1] / d[0], d[2] / d[0]]
}

/// The magnitude in dB of `sections` at `frequency`.
private func magnitude(_ sections: [[Double]], at frequency: Double, rate: Int) -> Double {
    let w = 2 * Double.pi * frequency / Double(rate)
    let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
    return sections.reduce(0) { sum, k in
        let (topReal, topImaginary) = (k[0] + k[1] * c1 + k[2] * c2, k[1] * s1 + k[2] * s2)
        let (bottomReal, bottomImaginary) = (1 + k[3] * c1 + k[4] * c2, k[3] * s1 + k[4] * s2)
        let top = topReal * topReal + topImaginary * topImaginary
        return sum + 10 * log10(top / (bottomReal * bottomReal + bottomImaginary * bottomImaginary))
    }
}

/// The first `count` frames of the impulse response of `sections`, in direct form I.
private func impulse(_ sections: [[Double]], count: Int) -> [Double] {
    var h = [Double](repeating: 0, count: count)
    h[0] = 1
    for k in sections {
        var (x1, x2, y1, y2) = (0.0, 0.0, 0.0, 0.0)
        for n in h.indices {
            let y = k[0] * h[n] + k[1] * x1 + k[2] * x2 - k[3] * y1 - k[4] * y2
            (x2, x1, y2, y1) = (x1, h[n], y1, y)
            h[n] = y
        }
    }
    return h
}

/// The sum of |h(k)| for k >= `start`.
private func tailSum(_ h: [Double], from start: Int) -> Double {
    h[start...].reduce(0) { $0 + abs($1) }
}

/// An EQ in steps, with its oracle: each band as (Hz, tenths of a dB, hundredths of a Q), with no
/// Q for a shelf. The defaults are the values of the flat EQ.
struct Spec: Sendable, CustomStringConvertible {
    var highPass: Int?
    var low: (Int, Int, Int?) = (100, 0, nil)
    var mid: (Int, Int, Int) = (1_000, 0, 100)
    var high: (Int, Int, Int?) = (8_000, 0, nil)
    var bypassed = false

    var description: String {
        let pass = highPass.map { "\($0) Hz" } ?? "off"
        return "high-pass \(pass), low \(low), mid \(mid), high \(high)\(bypassed ? ", bypassed" : "")"
    }

    func eq() throws -> TrackEQ {
        func band(_ value: (Int, Int, Int?)) throws -> TrackEQ.Band {
            let gain = try #require(TrackEQ.Gain(tenths: value.1))
            guard let hundredths = value.2 else { return TrackEQ.Band(hertz: value.0, gain: gain, shape: .shelf) }
            let q = try #require(TrackEQ.Q(hundredths: hundredths))
            return TrackEQ.Band(hertz: value.0, gain: gain, shape: .peak(q))
        }
        let gain = try #require(TrackEQ.Gain(tenths: mid.1))
        let q = try #require(TrackEQ.Q(hundredths: mid.2))
        var pass: TrackEQ.HighPass?
        if let highPass {
            let value = try #require(TrackEQ.HighPass(hertz: highPass))
            pass = value
        }
        return try TrackEQ(
            highPass: pass, low: band(low), mid: TrackEQ.Peak(hertz: mid.0, gain: gain, q: q), high: band(high),
            isBypassed: bypassed)
    }

    /// The cookbook sections of each band, a band at 0 dB included (it is the identity), and none
    /// for a bypassed EQ.
    func sections(rate: Int) -> [[Double]] {
        guard !bypassed else { return [] }
        func shape(_ hundredths: Int?, shelf: Shape) -> Shape {
            guard let hundredths else { return shelf }
            return .peak(Double(hundredths) / 100)
        }
        var sections = highPass.map { [cookbook(.highPass, $0, 0, rate: rate)] } ?? []
        sections.append(cookbook(shape(low.2, shelf: .lowShelf), low.0, Double(low.1) / 10, rate: rate))
        sections.append(cookbook(.peak(Double(mid.2) / 100), mid.0, Double(mid.1) / 10, rate: rate))
        sections.append(cookbook(shape(high.2, shelf: .highShelf), high.0, Double(high.1) / 10, rate: rate))
        return sections
    }
}

/// A problem of the cut of `spec` at `rate`, else nil: h must be the cookbook response, and L the
/// smallest m with the sum of |h(k)| for k >= m at 1e-5 or less. The oracle runs to 4 x C, and
/// the bounds allow for the rounding of the two sums.
private func cutProblem(_ spec: Spec, rate: Int) throws -> String? {
    let context = MatchFilter(sampleRate: rate).contextFrames
    let cut = EQSections(try spec.eq(), sampleRate: rate).impulseResponse(context: context)
    guard !cut.isEmpty else { return "\(rate) Hz, \(spec): no tap" }
    let oracle = impulse(spec.sections(rate: rate), count: 4 * context)
    let sameTaps = zip(cut, oracle).allSatisfy { abs($0 - $1) <= 1e-9 }
    let (past, pastOneLess) = (tailSum(oracle, from: cut.count), tailSum(oracle, from: cut.count - 1))
    guard sameTaps, past <= 1e-5 * (1 + 1e-9), pastOneLess > 1e-5 * (1 - 1e-9) else {
        return "\(rate) Hz, \(spec): L \(cut.count), same taps \(sameTaps), tails \(past) and \(pastOneLess)"
    }
    return nil
}

/// The response points of `spec` at `rate` over 0.01 dB from the cookbook magnitude.
private func responseProblems(_ spec: Spec, rate: Int, frequencies: [Double]) throws -> [String] {
    let sections = EQSections(try spec.eq(), sampleRate: rate)
    let oracle = spec.sections(rate: rate)
    return frequencies.compactMap { frequency in
        let (played, wanted) = (sections.response(at: frequency), magnitude(oracle, at: frequency, rate: rate))
        guard abs(played - wanted) > 0.01 else { return nil }
        return "\(rate) Hz, \(spec), \(frequency) Hz: \(played) dB for \(wanted)"
    }
}

/// The track EQ designer (decision 0083 D2; criteria C5 a and C16): the sections of each slot, the
/// impulse response cut at L, and the magnitude that the curve of the app draws.
@Suite struct EQSectionsTests {
    private static let rates = [44_100, 48_000, 96_000]
    private static let presets = [
        Spec(),
        Spec(highPass: 80, low: (200, -20, nil), mid: (3_000, 20, 100), high: (10_000, 20, nil)),
        Spec(highPass: 300, low: (100, 0, nil), mid: (1_500, 40, 70), high: (3_400, -120, nil)),
        Spec(highPass: 60, low: (150, 30, nil), mid: (2_500, -15, 100), high: (8_000, -20, nil)),
    ]
    static let voice = presets[1]
    /// The corner of each band with the longest ring at 48 kHz, all together.
    private static let worst = Spec(highPass: 40, low: (60, 120, 80), mid: (250, 120, 300), high: (2_000, 120, 300))
    /// The longest ring of probe U1d at each rate (record 0083 D1), and the longest mix of three wide cuts.
    static let longest = Spec(highPass: 45, low: (60, 120, 80), mid: (250, 120, 50), high: (2_000, -120, 50))
    private static let wideCuts = Spec(low: (60, -120, 50), mid: (250, -120, 50), high: (2_000, -120, 50))

    /// The corners of the D1 ranges, each band alone, and the cases where two bands meet (record
    /// 0083 D2): a high-pass at the low band frequency, and a low peak at the mid frequency.
    private static let corners: [Spec] = {
        var specs = [Spec(highPass: 40), Spec(highPass: 400), EQSectionsTests.worst]
        specs += [EQSectionsTests.longest, EQSectionsTests.wideCuts]
        for hertz in [60, 500] {
            for tenths in [120, -120] {
                for q in [nil, 50, 80] as [Int?] { specs.append(Spec(low: (hertz, tenths, q))) }
            }
        }
        for hertz in [250, 8_000] {
            for tenths in [120, -120] {
                for q in [50, 300] { specs.append(Spec(mid: (hertz, tenths, q))) }
            }
        }
        for hertz in [2_000, 16_000] {
            for tenths in [120, -120] {
                for q in [nil, 50, 300] as [Int?] { specs.append(Spec(high: (hertz, tenths, q))) }
            }
        }
        for highPass in [40, 42, 45, 50, 60] { specs.append(Spec(highPass: highPass, low: (60, 120, 80))) }
        specs.append(Spec(highPass: 60, low: (60, 120, nil)))
        for hertz in [250, 300, 400, 500] {
            specs.append(Spec(low: (hertz, 120, 80), mid: (hertz, 120, 300)))
            specs.append(
                Spec(highPass: min(hertz, 400), low: (hertz, 120, 80), mid: (hertz, 120, 300), high: (2_000, 120, 300)))
        }
        return specs
    }()

    /// C5 (a): at 44.1, 48, and 96 kHz, each corner has a cut length L at most the match context C.
    /// The longest L is the worst case of record 0083 D1 (`longest`), within 2 frames, so the
    /// corners reach it.
    @Test func eachCornerFitsTheContext() throws {
        let probe = [44_100: 5_065, 48_000: 5_513, 96_000: 11_025]
        var over: [String] = []
        var longest: [String] = []
        for rate in Self.rates {
            let context = MatchFilter(sampleRate: rate).contextFrames
            var largest = 0
            for spec in Self.corners {
                let length = EQSections(try spec.eq(), sampleRate: rate).impulseResponse(context: context).count
                largest = max(largest, length)
                if length > context { over.append("\(rate) Hz, \(spec): L \(length)") }
            }
            let wanted = try #require(probe[rate])
            if abs(largest - wanted) > 2 { longest.append("\(rate) Hz: \(largest) for \(wanted)") }
        }
        #expect(over.isEmpty, "\(over.count) corner cases over the context: \(over.prefix(3))")
        #expect(longest.isEmpty, "the longest L is not the one of the probe: \(longest)")
    }

    /// A band at 0 dB, an off high-pass, a band at or over 0.45 x the rate, and each band of a
    /// bypassed EQ make no section; each other band makes one in its slot. With no section, the EQ
    /// is 0 dB at each frequency and its impulse response is one unit tap.
    @Test func aFlatEQMakesNoSection() throws {
        var bypassed = Self.voice
        bypassed.bypassed = true
        var midAtZero = Self.voice
        midAtZero.mid = (3_000, 0, 100)
        // (EQ, rate, the slots that make a section: high-pass, low, mid, high). 0.45 x 32 kHz is 14,400 Hz.
        let cases: [(Spec, Int, [Bool])] = [
            (Spec(), 48_000, [false, false, false, false]),
            (bypassed, 48_000, [false, false, false, false]),
            (Self.voice, 48_000, [true, true, true, true]),
            (midAtZero, 48_000, [true, true, false, true]),
            (Spec(high: (14_400, 120, 300)), 32_000, [false, false, false, false]),
            (Spec(high: (14_399, 120, 300)), 32_000, [false, false, false, true]),
        ]
        for (spec, rate, wanted) in cases {
            let slots = EQSections(try spec.eq(), sampleRate: rate).slots.map { $0 != nil }
            #expect(slots == wanted, "\(spec) at \(rate) Hz")
        }
        for spec in [Spec(), bypassed] {
            let sections = EQSections(try spec.eq(), sampleRate: 48_000)
            let off = [20.0, 1_000, 21_000].map { sections.response(at: $0) }.filter { $0 != 0 }
            #expect(off.isEmpty, "\(spec): \(off)")
            #expect(sections.impulseResponse(context: 8_192) == [1], "\(spec)")
        }
    }

    /// C5 (a): for each preset, the worst corner, and two narrow corners at 44.1, 48, and 96 kHz,
    /// h is the cookbook response, the sum past L is at most 1e-5, and the sum past L - 1 is over it.
    @Test func theImpulseResponseEndsAtTheCut() throws {
        var problems: [String] = []
        for rate in Self.rates {
            for spec in Self.presets + [Self.worst, Spec(mid: (8_000, 120, 50)), Spec(high: (16_000, -120, 50))] {
                if let problem = try cutProblem(spec, rate: rate) { problems.append(problem) }
            }
        }
        #expect(problems.isEmpty, "\(problems.count) cuts off the cookbook tail: \(problems.prefix(3))")
    }

    /// C16: at 200 log-spaced frequencies from 20 Hz to 0.45 x the rate, the magnitude of the
    /// sections is the cookbook magnitude within 0.01 dB, for each preset, the worst corner, a
    /// bypassed EQ, and two shelf corners. The bound tells a 0.1 dB change of a band.
    @Test func theResponseIsTheCookbookMagnitude() throws {
        var bypassed = Self.voice
        bypassed.bypassed = true
        let specs = Self.presets + [Self.worst, bypassed, Spec(low: (60, 120, nil)), Spec(high: (16_000, -120, nil))]
        var problems: [String] = []
        for rate in Self.rates {
            let top = 0.45 * Double(rate)
            let frequencies = (0..<200).map { 20 * pow(top / 20, Double($0) / 199) }
            for spec in specs { problems += try responseProblems(spec, rate: rate, frequencies: frequencies) }
        }
        let count = problems.count
        #expect(problems.isEmpty, "\(count) response points over 0.01 dB from the cookbook: \(problems.prefix(3))")
        var near = Self.voice
        near.mid = (3_000, 21, 100)
        let played = EQSections(try Self.voice.eq(), sampleRate: 48_000).response(at: 3_000)
        let gap = abs(played - magnitude(near.sections(rate: 48_000), at: 3_000, rate: 48_000))
        #expect(gap > 0.05, "the Voice EQ at 3 kHz is \(gap) dB from the oracle with the mid at +2.1 dB")
    }

    /// C16: the curve of a track is the EQ magnitude plus the match gain at its amount. A track with
    /// no match or a bypassed match gets the EQ alone, and a flat EQ adds nothing to the match. At a
    /// band center, the match gain is the band gain of the match at its amount.
    @Test func theCurveAddsTheMatchGain() throws {
        let tilt = (0..<ThirdOctave.bandCount).map { -12 + Double($0) }
        let amount = try #require(VoiceMatch.Amount(75))
        let match = try VoiceMatch(
            amount: amount, reference: "Host", curve: tilt, targetPowers: Array(repeating: 1, count: tilt.count))
        let matchGains = match.gains(at: amount).decibels
        let rate = 48_000
        let centers = ThirdOctave.centers
        let eqAlone = centers.map { magnitude(Self.voice.sections(rate: rate), at: $0, rate: rate) }
        let both = zip(eqAlone, matchGains).map { $0 + $1 }
        func differs(_ track: Track, _ wanted: [Double]) -> Bool {
            let curve = TrackCurve.decibels(of: track, at: centers, sampleRate: rate)
            return curve.count != wanted.count || zip(curve, wanted).contains { abs($0 - $1) > 1e-6 }
        }
        var track = Track(id: "t", name: "Host", layout: .mono)
        track.eq = try Self.voice.eq()
        track.match = match
        #expect(!differs(track, both), "the curve of the match and the Voice EQ")
        track.match = match.with(isBypassed: true)
        #expect(!differs(track, eqAlone), "the curve of the Voice EQ with a bypassed match")
        track.match = nil
        #expect(!differs(track, eqAlone), "the curve of the Voice EQ with no match")
        track.eq = .flat
        track.match = match
        #expect(!differs(track, matchGains), "the curve of the match with the flat EQ")
    }

    /// A seeded random EQ inside the D1 ranges, at a random rate, ends at its cut and has the
    /// cookbook magnitude.
    @Test func aRandomEQMeetsTheCookbook() throws {
        var random = SeededGenerator(seed: 83)
        var problems: [String] = []
        for _ in 0..<40 {
            let rate = Self.rates[Int.random(in: 0..<Self.rates.count, using: &random)]
            func value(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &random) }
            func maybe(_ range: ClosedRange<Int>) -> Int? { Bool.random(using: &random) ? nil : value(range) }
            let highPass = maybe(40...400)
            let low = (value(60...500), value(-120...120), maybe(50...80))
            let mid = (value(250...8_000), value(-120...120), value(50...300))
            let high = (value(2_000...16_000), value(-120...120), maybe(50...300))
            let spec = Spec(highPass: highPass, low: low, mid: mid, high: high)
            if let problem = try cutProblem(spec, rate: rate) { problems.append(problem) }
            let frequencies = [20.0, 63, 200, 1_000, 3_000, 8_000, 16_000]
            problems += try responseProblems(spec, rate: rate, frequencies: frequencies)
        }
        #expect(problems.isEmpty, "\(problems.count) random EQ problems: \(problems.prefix(3))")
    }
}
