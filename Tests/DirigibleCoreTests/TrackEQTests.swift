import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track EQ (decision 0083 D1, criterion C1): the checks keep each range end
/// and refuse the next step, a refusal names its band, a new track has the flat EQ, and each preset
/// holds its values.
struct TrackEQTests {
    /// C1: the init keeps each frequency at a range end and a low peak Q of 0.80, with each value
    /// as given.
    @Test func theInitKeepsEachRangeEnd() throws {
        let lowQ = try #require(TrackEQ.Q(hundredths: 80))
        let highQ = try #require(TrackEQ.Q(hundredths: 300))
        let low = try trackEQ(low: (60, 120, 80)).low
        #expect(low.hertz == 60 && low.gain.tenths == 120 && low.shape == .peak(lowQ))
        let mid = try trackEQ(mid: (250, -120, 300)).mid
        #expect(mid.hertz == 250 && mid.gain.tenths == -120 && mid.q.hundredths == 300)
        #expect(try trackEQ(low: (500, 0, nil)).low.hertz == 500)
        #expect(try trackEQ(mid: (8_000, 0, 50)).mid.hertz == 8_000)
        let high = try trackEQ(high: (2_000, 0, 300)).high
        #expect(high.hertz == 2_000 && high.shape == .peak(highQ))
        #expect(try trackEQ(high: (16_000, 0, nil)).high.hertz == 16_000)
        #expect(try trackEQ(highPass: 40).highPass?.hertz == 40)
        let bypassed = try trackEQ(highPass: 400, bypassed: true)
        #expect(bypassed.highPass?.hertz == 400 && bypassed.isBypassed)
    }

    /// C1: a frequency one step outside its band range, and a low peak Q of 0.81, throw the band.
    @Test func theInitRefusesTheNextStepWithItsBand() throws {
        let refused: [(TrackEQ.Field, () throws -> TrackEQ)] = [
            (.low, { try trackEQ(low: (59, 0, nil)) }),
            (.low, { try trackEQ(low: (501, 0, 50)) }),
            (.low, { try trackEQ(low: (60, 120, 81)) }),
            (.mid, { try trackEQ(mid: (249, 0, 100)) }),
            (.mid, { try trackEQ(mid: (8_001, 0, 100)) }),
            (.high, { try trackEQ(high: (1_999, 0, nil)) }),
            (.high, { try trackEQ(high: (16_001, 0, 50)) }),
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
        let flat = try trackEQ()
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

        try session.setEQ(["a": try trackEQ(bypassed: true)])
        #expect(session.track("a")?.eq == .flat && session.fileVersion == version, "the flat EQ, no new version")

        let parts: [(String, TrackEQ)] = [
            ("high-pass", try trackEQ(highPass: 40, bypassed: true)),
            ("low", try trackEQ(low: (100, 1, nil), bypassed: true)),
            ("mid", try trackEQ(mid: (1_001, 0, 100), bypassed: true)),
            ("high", try trackEQ(high: (8_000, 0, 50), bypassed: true)),
        ]
        for (part, eq) in parts {
            #expect(eq.isBypassed && eq != .flat, "a bypassed EQ with another \(part) keeps its bypass")
        }
    }

    /// Each preset holds its values, each inside the ranges of the checked init.
    @Test func eachPresetHoldsItsValues() throws {
        let values: [TrackEQ.Preset: TrackEQ] = [
            .flat: try trackEQ(),
            .voice: try trackEQ(highPass: 80, low: (200, -20, nil), mid: (3_000, 20, 100), high: (10_000, 20, nil)),
            .phone: try trackEQ(highPass: 300, low: (100, 0, nil), mid: (1_500, 40, 70), high: (3_400, -120, nil)),
            .warm: try trackEQ(highPass: 60, low: (150, 30, nil), mid: (2_500, -15, 100), high: (8_000, -20, nil)),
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
