import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track EQ (decision 0083 D1, criterion C1): the checks keep each range end
/// and refuse the next step, a refusal names its band, a new track has the flat EQ, and each preset
/// holds its values.
struct TrackEQTests {
    /// An EQ from steps through the checked init: each band as (Hz, tenths of a dB, hundredths of a
    /// Q), with no Q for a shelf. The defaults are the values of the flat EQ.
    static func eq(
        highPass: Int? = nil, low: (Int, Int, Int?) = (100, 0, nil), mid: (Int, Int, Int) = (1_000, 0, 100),
        high: (Int, Int, Int?) = (8_000, 0, nil), bypassed: Bool = false
    ) throws -> TrackEQ {
        func band(_ value: (Int, Int, Int?)) throws -> TrackEQ.Band {
            let gain = try #require(TrackEQ.Gain(tenths: value.1))
            guard let hundredths = value.2 else { return TrackEQ.Band(hertz: value.0, gain: gain, shape: .shelf) }
            let q = try #require(TrackEQ.Q(hundredths: hundredths))
            return TrackEQ.Band(hertz: value.0, gain: gain, shape: .peak(q))
        }
        let gain = try #require(TrackEQ.Gain(tenths: mid.1))
        let q = try #require(TrackEQ.Q(hundredths: mid.2))
        let peak = TrackEQ.Peak(hertz: mid.0, gain: gain, q: q)
        var pass: TrackEQ.HighPass?
        if let highPass {
            let value = try #require(TrackEQ.HighPass(hertz: highPass))
            pass = value
        }
        return try TrackEQ(highPass: pass, low: band(low), mid: peak, high: band(high), isBypassed: bypassed)
    }

    /// C1: the init keeps each frequency at a range end and a low peak Q of 0.80, with each value
    /// as given.
    @Test func theInitKeepsEachRangeEnd() throws {
        let lowQ = try #require(TrackEQ.Q(hundredths: 80))
        let highQ = try #require(TrackEQ.Q(hundredths: 300))
        let low = try Self.eq(low: (60, 120, 80)).low
        #expect(low.hertz == 60 && low.gain.tenths == 120 && low.shape == .peak(lowQ))
        let mid = try Self.eq(mid: (250, -120, 300)).mid
        #expect(mid.hertz == 250 && mid.gain.tenths == -120 && mid.q.hundredths == 300)
        #expect(try Self.eq(low: (500, 0, nil)).low.hertz == 500)
        #expect(try Self.eq(mid: (8_000, 0, 50)).mid.hertz == 8_000)
        let high = try Self.eq(high: (2_000, 0, 300)).high
        #expect(high.hertz == 2_000 && high.shape == .peak(highQ))
        #expect(try Self.eq(high: (16_000, 0, nil)).high.hertz == 16_000)
        #expect(try Self.eq(highPass: 40).highPass?.hertz == 40)
        let bypassed = try Self.eq(highPass: 400, bypassed: true)
        #expect(bypassed.highPass?.hertz == 400 && bypassed.isBypassed)
    }

    /// C1: a frequency one step outside its band range, and a low peak Q of 0.81, throw the band.
    @Test func theInitRefusesTheNextStepWithItsBand() throws {
        let refused: [(TrackEQ.Field, () throws -> TrackEQ)] = [
            (.low, { try Self.eq(low: (59, 0, nil)) }),
            (.low, { try Self.eq(low: (501, 0, 50)) }),
            (.low, { try Self.eq(low: (60, 120, 81)) }),
            (.mid, { try Self.eq(mid: (249, 0, 100)) }),
            (.mid, { try Self.eq(mid: (8_001, 0, 100)) }),
            (.high, { try Self.eq(high: (1_999, 0, nil)) }),
            (.high, { try Self.eq(high: (16_001, 0, 50)) }),
        ]
        for (band, make) in refused {
            #expect(throws: band) { try make() }
        }
        #expect([TrackEQ.Field.low, .mid, .high].map(\.rawValue) == ["low", "mid", "high"])
    }

    /// C1: the gain, the Q, and the high-pass keep each range end and refuse the next step.
    @Test func thePartsRefuseTheNextStep() {
        #expect(TrackEQ.Gain(tenths: 120)?.decibels == 12 && TrackEQ.Gain(tenths: -120)?.decibels == -12)
        #expect(TrackEQ.Gain(tenths: 121) == nil && TrackEQ.Gain(tenths: -121) == nil)
        #expect(TrackEQ.Q(hundredths: 300)?.value == 3 && TrackEQ.Q(hundredths: 50)?.value == 0.5)
        #expect(TrackEQ.Q(hundredths: 301) == nil && TrackEQ.Q(hundredths: 49) == nil)
        #expect(TrackEQ.HighPass(hertz: 40)?.hertz == 40 && TrackEQ.HighPass(hertz: 400)?.hertz == 400)
        #expect(TrackEQ.HighPass(hertz: 39) == nil && TrackEQ.HighPass(hertz: 401) == nil)
    }

    /// A new track has the flat EQ: no high-pass, each band at 0 dB, not bypassed.
    @Test func aNewTrackHasTheFlatEQ() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        let eq = try #require(session.track("a")?.eq)
        let flat = try Self.eq()
        #expect(eq == .flat && eq == flat)
        #expect(eq.highPass == nil && !eq.isBypassed)
        #expect([eq.low.gain, eq.mid.gain, eq.high.gain].allSatisfy { $0 == .zero })
    }

    /// D1: the flat values with the bypass on are the flat EQ, so `setEQ` removes the EQ and the file
    /// keeps its version. A bypassed EQ that differs from flat in one part keeps its bypass.
    @Test func aBypassedFlatEQIsTheFlatEQ() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        let version = session.fileVersion

        try session.setEQ(["a": try Self.eq(bypassed: true)])
        #expect(session.track("a")?.eq == .flat && session.fileVersion == version, "the flat EQ, no new version")

        let parts: [(String, TrackEQ)] = [
            ("high-pass", try Self.eq(highPass: 40, bypassed: true)),
            ("low", try Self.eq(low: (100, 1, nil), bypassed: true)),
            ("mid", try Self.eq(mid: (1_001, 0, 100), bypassed: true)),
            ("high", try Self.eq(high: (8_000, 0, 50), bypassed: true)),
        ]
        for (part, eq) in parts {
            #expect(eq.isBypassed && eq != .flat, "a bypassed EQ with another \(part) keeps its bypass")
        }
    }

    /// Each preset holds its values, each inside the ranges of the checked init.
    @Test func eachPresetHoldsItsValues() throws {
        let values: [TrackEQ.Preset: TrackEQ] = [
            .flat: try Self.eq(),
            .voice: try Self.eq(highPass: 80, low: (200, -20, nil), mid: (3_000, 20, 100), high: (10_000, 20, nil)),
            .phone: try Self.eq(highPass: 300, low: (100, 0, nil), mid: (1_500, 40, 70), high: (3_400, -120, nil)),
            .warm: try Self.eq(highPass: 60, low: (150, 30, nil), mid: (2_500, -15, 100), high: (8_000, -20, nil)),
        ]
        #expect(TrackEQ.Preset.allCases.map(\.rawValue) == ["flat", "voice", "phone", "warm"])
        for preset in TrackEQ.Preset.allCases {
            #expect(preset.eq == values[preset], "\(preset)")
        }
    }

    /// The EQ plays unless it is flat or bypassed.
    @Test func playsOnlyWhenNotFlatAndNotBypassed() throws {
        let voice = TrackEQ.Preset.voice.eq
        let bypassed = try TrackEQ(
            highPass: voice.highPass, low: voice.low, mid: voice.mid, high: voice.high, isBypassed: true)
        #expect(!TrackEQ.flat.plays, "flat")
        #expect(voice.plays, "voice")
        #expect(!bypassed.plays, "voice bypassed")
    }
}
