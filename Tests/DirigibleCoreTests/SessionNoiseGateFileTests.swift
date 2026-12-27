import Foundation
import Testing

@testable import DirigibleCore

/// The `<noisegate>` element of a track (decision 0088 D8, criterion C9): each field saves and reads
/// back, `off` writes no element (0024 P6), and each bad value is refused with its attribute.
struct SessionNoiseGateFileTests: EditedTrackEffectFile {
    let files = SessionFileTests()

    static var effect: WritableKeyPath<Track, TrackNoiseGate> { \.noiseGate }
    static var sample: TrackNoiseGate { get throws { try gate(-55, 20) } }

    static func gate(_ threshold: Int, _ range: Int, bypassed: Bool = false) throws -> TrackNoiseGate {
        let value: NoiseGate = try #require(NoiseGate(threshold: threshold, range: range))
        return TrackNoiseGate(value, isBypassed: bypassed)
    }

    /// 0024 P6: `off` writes no element and the version of the other data, also after the last noise
    /// gate goes off, with the same bytes as before. A bypassed noise gate keeps its version.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackNoiseGate(nil, isBypassed: true), session, tracks: ["t2"])
        let before = try session.checkedData()
        #expect(!Self.written(before).contains("<noisegate"), "P6: off writes no element, also with a bypass")
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.gate(-55, 20), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == noiseGateSessionVersion, "two tracks with a noise gate")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == noiseGateSessionVersion, "one track keeps its noise gate")
        session = Self.with(try Self.gate(-55, 20, bypassed: true), session, tracks: ["t2"])
        #expect(session.fileVersion == noiseGateSessionVersion, "a bypassed noise gate keeps its value")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last noise gate goes off")
    }

    /// Seeded: random noise gates, bypasses, and `off` on five tracks save and read back equal, at
    /// `noiseGateSessionVersion` when a track has a noise gate and at the version of the other data else.
    @Test(arguments: [UInt64(20_261_220)]) func randomNoiseGatesReadBackEqual(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var withAny = 0
        for _ in 0..<40 {
            var session = Session(sampleRate: 48_000)
            let gated = Bool.random(using: &random)
            for index in 0..<5 {
                let id = TrackID("t\(index)")
                try session.addTrack(id, name: "Track \(index)", layout: .mono)
                guard gated, Bool.random(using: &random) else { continue }
                let gate = try Self.gate(
                    Int.random(in: NoiseGate.thresholds, using: &random),
                    Int.random(in: NoiseGate.ranges, using: &random),
                    bypassed: Bool.random(using: &random))
                session = Self.with(gate, session, tracks: [id])
            }
            let hasGate = session.tracks.contains { $0.noiseGate != .off }
            if hasGate { withAny += 1 }
            let data = try session.checkedData()
            #expect(try Session(xml: data) == session, "seed \(seed)")
            let version = hasGate ? 28 : 1
            #expect(Self.written(data).contains(#"version="\#(version)""#), "seed \(seed)")
        }
        #expect(withAny > 0 && withAny < 40, "the cases hold both forms")
    }
}
