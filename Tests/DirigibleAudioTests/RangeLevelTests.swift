import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The level at the stop of a take over a range (decision 0031 **At stop**). A mono sine of 1 kHz at p dBFS reads
/// p - 3 LUFS, and the target of a mono track is -19 LUFS.
struct RangeLevelTests {
    func stop(_ fixture: RangeTake) async throws -> TakeOutcome {
        let outcome = try await completeTake(
            of: fixture.package.read(), lock: PackageLock(fixture.package.url), level: true)
        #expect(outcome.error == nil)
        return outcome
    }

    /// Expects `lufs` within 0.1 LU from the new clips of `track` together, with their gains.
    func expectLoudness(
        _ lufs: Double, of outcome: TakeOutcome, _ fixture: RangeTake, track: TrackID = "t1",
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let parts = try RangeTake.lane(outcome.session, track).filter { $0.file != "old" }.map { clip in
            try clipLoudness(clip, in: outcome.session, package: fixture.package.url).loudness.withGain(clip.gain)
        }
        let value = try #require(Loudness(union: parts).integrated?.value, sourceLocation: sourceLocation)
        #expect(abs(value - lufs) <= 0.1, "\(track) is at \(value) LUFS", sourceLocation: sourceLocation)
    }

    /// The old passage is 14 LU under the target.
    @Test func aNewReadingGetsTheLoudnessOfTheOldPassage() async throws {
        let fixture = try RangeTake(old: [(10, -30)])
        try fixture.segment(at: 0, seconds: 3, dBFS: -36)

        try expectLoudness(-33, of: await stop(fixture), fixture)
    }

    enum NoLevel: String, CaseIterable, CustomTestStringConvertible {
        /// The old passage is 16 LU under the target, or is digital silence, or the new reading has 0.3 s.
        case quietPassage, silentPassage, shortReading
        var testDescription: String { rawValue }
    }

    @Test(arguments: NoLevel.allCases) func aTakeWithNothingToCompareKeepsTheCopiedGain(reason: NoLevel) async throws {
        let old: [(seconds: Double, dBFS: Double)] =
            switch reason {
            case .quietPassage: [(10, -30)]
            case .silentPassage: [(2, -20), (2, -.infinity), (6, -20)]
            case .shortReading: [(10, -20)]
            }
        let fixture = try RangeTake(old: old)
        let gain = try #require(Gain(dB: -2))
        try fixture.edit { try $0.setGains(["old-t1": gain]) }
        try fixture.segment(at: 0, seconds: reason == .shortReading ? 0.3 : 3, dBFS: -40)

        let outcome = try await stop(fixture)

        #expect(outcome.session.clip("take1-1-1")?.clip.gain == gain)
        #expect(outcome.beforeLevel == nil, "the level has no undo entry")
    }

    @Test func theLevelStopsAtTheGainLimit() async throws {
        let fixture = try RangeTake(old: [(10, -20)])
        try fixture.segment(at: 0, seconds: 3, dBFS: -50)

        #expect(try await stop(fixture).session.clip("take1-1-1")?.clip.gain.dB == 20)
    }

    @Test func twoSegmentsOfOneArmGetOneDelta() async throws {
        let fixture = try RangeTake(old: [(10, -20)])
        try fixture.segment(at: 0, seconds: 0.8, dBFS: -30)
        try fixture.segment(2, at: 57_600, seconds: 2, dBFS: -36)

        let outcome = try await stop(fixture)

        let gains = RangeTake.lane(outcome.session).filter { $0.file != "old" }.map(\.gain)
        #expect(gains.count == 2)
        #expect(gains.first == gains.last)
        try expectLoudness(-23, of: outcome, fixture)
    }

    /// The old file is louder from 1 s after the start of the range, and the take has 1 s.
    @Test func aTakeThatEndsEarlyReadsOnlyTheAudioThatItReplaces() async throws {
        let fixture = try RangeTake(old: [(3, -30), (7, -20)])
        try fixture.segment(at: 0, seconds: 1, dBFS: -36)

        try expectLoudness(-33, of: await stop(fixture), fixture)
    }

    /// The take of 1 s replaces the range of 2 s when it moves the later audio. With another voice in the range it
    /// replaces only its own length.
    @Test(arguments: [true, false]) func aFreeTakeGetsTheLoudnessOfAllTheAudioThatItReplaces(moves: Bool) async throws {
        let fixture = try RangeTake(
            tracks: ["t1", "t2"], armed: ["t1"], range: Recording.Range(end: 192_000, length: .free),
            old: [(3, -30), (7, -20)])
        if moves { try fixture.edit { try $0.clear(96_000..<192_000, on: ["t2"]) } }
        let replaced = Clip(id: "replaced", file: "old", start: 0, offset: 96_000, length: moves ? 96_000 : 48_000)
        let loudness = try clipLoudness(replaced, in: fixture.package.read(), package: fixture.package.url).loudness
        let expected = try #require(loudness.integrated?.value)
        try fixture.segment(at: 0, seconds: 1, dBFS: -36)

        try expectLoudness(expected, of: await stop(fixture), fixture)
    }

    /// The passage of `t2` has a clip gain of -6 dB.
    @Test func eachArmGetsTheLoudnessOfItsOwnPassage() async throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"], old: [(10, -20)])
        let gain = try #require(Gain(dB: -6))
        try fixture.edit { try $0.setGains(["old-t2": gain]) }
        for arm in 1...2 { try fixture.segment(arm: arm, at: 0, seconds: 3, dBFS: -36) }

        let outcome = try await stop(fixture)

        try expectLoudness(-23, of: outcome, fixture, track: "t1")
        try expectLoudness(-29, of: outcome, fixture, track: "t2")
    }
}
