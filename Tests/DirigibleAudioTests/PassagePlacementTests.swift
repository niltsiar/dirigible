import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The reading that a placement at the recorded time of a take over a range keeps (decisions 0021 and 0090, C10), and
/// a take whose reading the package cannot save (C8).
struct PassagePlacementTests {
    /// The passage of take 1 when take 2 starts.
    enum Start: String, CaseIterable, CustomTestStringConvertible {
        case noPassage, partOfIt, afterASwap
        var testDescription: String { rawValue }
    }

    /// The user undoes the take and places its segment.
    @Test(arguments: Start.allCases) @MainActor func aPlacementKeepsTheOldReading(start: Start) async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: -4_800, seconds: 3)
        if start != .noPassage {
            var session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session
            if start == .afterASwap { try session.useReading(1, of: "take-1-1") }
            if start == .partOfIt {
                try fixture.next(
                    2, after: session, from: 144_000, over: Recording.Range(end: 240_000, length: .fixed))
            } else {
                try fixture.next(2, after: session)
            }
            try fixture.segment(take: 2, at: -4_800, seconds: 3)
        }
        let finalized = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session
        try fixture.edit { try $0.setRecording(nil) }
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))

        _ = try await studio.place(SegmentName(take: start == .noPassage ? 1 : 2, arm: 1, segment: 1))

        let passage = try #require(studio.session.passages.first)
        #expect(passage.readings.map(\.number) == (start == .noPassage ? [1, 2] : [1, 2, 3]))
        #expect(passage.playing == passage.readings.count)
        let isEqual = studio.session == finalized
        #expect(isEqual, "the session of the finalize")
    }

    /// The finalize left segment 1 out, and the user places it after the take.
    @Test @MainActor func aPlacementOfALeftOutSegmentJoinsThePassageOfItsTake() async throws {
        let fixture = try RangeTake()
        try fixture.segment(2, at: 72_000, seconds: 2)
        let take = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session
        try take.write(to: fixture.package.url)
        try fixture.segment(at: 0, seconds: 0.5)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))

        _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1))

        #expect(studio.session.passages.map(\.id) == ["take-1-1"])
        let readings = PassageFinalizeTests.readings(studio.session)
        #expect(readings.first?.clips == [PassageFinalizeTests.old])
        #expect(
            readings.map { $0.clips.map(\.file) } == [
                ["old"], ["old", "take1-1-2"], ["take1-1-1", "old", "take1-1-2"],
            ])
    }

    /// The track of the call and not the track of the arm gets the clip and the passage.
    @Test @MainActor func aPlacementOnAnotherTrackKeepsTheOldReadingOfThatTrack() async throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"], armed: ["t1"])
        try fixture.segment(at: 0, seconds: 3)
        _ = try finalizeTake(of: fixture.package.read(), in: fixture.package.url)
        try fixture.edit { try $0.setRecording(nil) }
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))

        _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1), on: "t2")

        #expect(studio.session.passages.map(\.id) == ["take-1-1"])
        #expect(PassageFinalizeTests.readings(studio.session).first?.clips.map(\.id) == ["old-t2"])
        #expect(studio.session.clip("take1-1-1")?.clip.link?.passage == "take-1-1")
    }

    enum Save: CaseIterable { case take, placement }

    /// Only the session where the clip of the take has a reading does not save, with `fault`.
    private static func outcome(
        _ save: Save, _ fixture: RangeTake, fault: SessionFileError
    ) async throws -> TakeOutcome {
        @Sendable func write(_ session: Session, _ lock: PackageLock) throws(SessionFileError) {
            guard session.clip("take1-1-1")?.clip.link == nil else { throw fault }
            try session.write(under: lock)
        }
        try fixture.segment(at: 0, seconds: 3)
        if save == .placement {
            _ = try finalizeTake(of: fixture.package.read(), in: fixture.package.url)
            try fixture.edit { try $0.setRecording(nil) }
        }
        let (session, lock) = (try fixture.package.read(), try PackageLock(fixture.package.url))
        switch save {
        case .take:
            return completeTake(of: session, lock: lock, level: false) { session throws(SessionFileError) in
                try write(session, lock)
            }
        case .placement:
            return await completePlacement(
                SegmentName(take: 1, arm: 1, segment: 1), track: nil, start: nil, of: session, lock: lock,
                environment: .test(TestHAL([])), recordings: nil, previous: fixture.package.url, write: write)
        }
    }

    /// The take is inside a passage, which keeps its clips at the two sides of the take.
    @Test(arguments: Save.allCases) func aReadingThatDoesNotReadBackIsLeftOut(save: Save) async throws {
        let fixture = try RangeTake()
        try fixture.edit { try RangeTake.addPassage(48_000..<240_000, to: &$0) }
        try fixture.addRecentBackup()
        let before = try fixture.package.read()

        let outcome = try await Self.outcome(save, fixture, fault: .wouldNotReadBack(nil))

        #expect(outcome.error == nil)
        #expect(outcome.lostReadings == ["t1"])
        let lane = try #require(outcome.session.track("t1")).clips
        #expect(
            lane.map(\.range) == [
                0..<48_000, 48_000..<96_000, 96_000..<192_000, 192_000..<240_000, 240_000..<480_000,
            ])
        #expect(lane.map(\.link?.position) == [nil, 0, nil, 144_000, nil])
        #expect(outcome.session.passages == before.passages)
        let isSaved = try fixture.package.read() == outcome.session
        #expect(isSaved)
        #expect(fixture.backups().contains { $0.tracks == before.tracks && $0.passages == before.passages })
    }

    /// The take replaces no audio on `t2`.
    @Test func aTrackWithNoOldAudioLosesNoReading() async throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"])
        try fixture.edit { try $0.clear(96_000..<192_000, on: ["t2"]) }
        try fixture.segment(arm: 2, at: 0, seconds: 3)

        let outcome = try await Self.outcome(.take, fixture, fault: .wouldNotReadBack(nil))

        #expect(outcome.session.clip("take1-2-1")?.track == "t2")
        #expect(outcome.lostReadings == ["t1"])
    }

    /// `Backups` is read-only, so the old audio would be in no session and in no backup.
    @Test(arguments: Save.allCases) func aLostReadingWithNoBackupKeepsTheTakeAsItWas(save: Save) async throws {
        let fixture = try RangeTake()
        try fixture.addRecentBackup()
        let backups = fixture.package.url.appending(path: "Backups").path
        try #require(chmod(backups, 0o500) == 0)
        defer { chmod(backups, 0o755) }

        let outcome = try await Self.outcome(save, fixture, fault: .wouldNotReadBack(nil))

        #expect(outcome.error != nil)
        #expect(outcome.lostReadings.isEmpty)
        #expect(outcome.session.clip("take1-1-1") == nil)
        let isUnchanged = try fixture.package.read() == outcome.session
        #expect(isUnchanged)
    }

    /// A full disk is no fault of the reading.
    @Test(arguments: Save.allCases) func anotherWriteFaultKeepsTheTakeAsItWas(save: Save) async throws {
        let fixture = try RangeTake()
        let fault = SessionFileError.writeFailed(step: "test", errno: ENOSPC)

        let outcome = try await Self.outcome(save, fixture, fault: fault)

        #expect(outcome.error == .file(fault))
        #expect(outcome.lostReadings.isEmpty)
        let isUnchanged = try fixture.package.read() == outcome.session
        #expect(isUnchanged)
        #expect(outcome.session.clip("take1-1-1") == nil)
    }
}
