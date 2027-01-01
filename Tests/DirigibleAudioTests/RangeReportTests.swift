import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The facts of a take over the range 96,000..<192,000 (decision 0090). `FinalizeRangePathTests` has the ways to the
/// timeline, and `RangeWarningTests` the texts.
struct RangeReportTests {
    private func report(_ fixture: RangeTake) async throws -> [RangeReport] {
        try await completeTake(of: fixture.package.read(), lock: PackageLock(fixture.package.url)).rangeReports
    }

    /// At 11,025 Hz, a loudness block has 4,412 frames, and 400 ms have 4,410.
    @Test(arguments: [11_025, 48_000]) func speechAfterTheRangeIsAFactAtEachRate(rate: Int) async throws {
        let fixture = try RangeTake(rate: rate)
        try fixture.segment(at: 0, seconds: 192_000 / Double(rate), dBFS: -20)

        #expect(try await report(fixture).map(\.speechAfterEnd) == ["take1-1-1"])
    }

    /// The device of the take came back after the end of the range.
    @Test func aSegmentAfterAFullRangeIsNoFact() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 2)
        try fixture.segment(2, at: 120_000, seconds: 1)

        #expect(try await report(fixture) == [RangeReport(take: 1, track: "t1", end: 192_000)])
    }

    /// The later audio moves back to the end of the take.
    @Test func aShortTakeOfFreeLengthLeavesNoOldAudio() async throws {
        let fixture = try RangeTake(range: Recording.Range(end: 192_000, length: .free))
        try fixture.segment(at: 0, seconds: 1, dBFS: -60)

        let outcome = try await completeTake(of: fixture.package.read(), lock: PackageLock(fixture.package.url))

        try #require(outcome.session.end == 432_000)
        #expect(outcome.rangeReports.map { $0.facts(in: outcome.session).oldAudio } == [nil])
    }

    /// A device that comes back gives a second segment. Each order of the placements fills the range.
    @Test(arguments: [[1, 2], [2, 1]]) @MainActor func aSegmentOfTheSameTakeIsNoOldAudio(order: [Int]) async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 1, dBFS: -60)
        try fixture.segment(2, at: 48_000, seconds: 1, dBFS: -60)
        try takeBack(fixture)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))

        for number in order { _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: number)) }

        #expect(studio.rangeReports == [RangeReport(take: 1, track: "t1", end: 192_000)])
    }

    /// Take 2 is late, and then the user places the segment of take 1, which ends before its range.
    @Test @MainActor func aPlacementOfAnotherTakeKeepsTheReport() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 1, dBFS: -60)
        try takeBack(fixture)
        try fixture.next(
            2, after: fixture.package.read(), from: 300_000, over: Recording.Range(end: 396_000, length: .fixed))
        try fixture.segment(take: 2, at: 4_800, seconds: 3, dBFS: -60)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))

        _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1))

        #expect(
            studio.rangeReports == [
                RangeReport(take: 2, track: "t1", end: 396_000, late: 4_800),
                RangeReport(take: 1, track: "t1", end: 192_000, oldAudio: 144_000..<192_000),
            ])
    }

    /// Segment 1 is late, and segment 2 starts after the range.
    @Test @MainActor func aPlacementWithNoClipKeepsTheReport() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 4_800, seconds: 3, dBFS: -60)
        try fixture.segment(2, at: 120_000, seconds: 1, dBFS: -60)
        try takeBack(fixture)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]))
        _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1))

        let clip = try await studio.place(SegmentName(take: 1, arm: 1, segment: 2))

        #expect(clip == nil)
        #expect(studio.rangeReports == [RangeReport(take: 1, track: "t1", end: 192_000, late: 4_800)])
    }

    /// The late clip of take 1 stays on the timeline, but its warning is not one of take 2.
    @Test @MainActor func theNextTakeStartsWithNoReport() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 4_800, seconds: 3, dBFS: -60)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([usbMic]))
        try #require(studio.rangeReports.map(\.late) == [4_800])

        _ = try await studio.startTake(armed: ["t1"], devices: [usbMic], playhead: 0, hostTimeNanos: takeStart)

        #expect(studio.rangeReports == [])
        try await studio.stopRecording()
    }

    @Test func aNewReportReplacesOnlyTheOneOfItsTakeAndTrack() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 1)
        let undone = try fixture.package.read()
        let session = try await completeTake(
            of: fixture.package.read(), lock: PackageLock(fixture.package.url)
        ).session
        let others = [
            RangeReport(take: 1, track: "t2", end: 192_000, late: 1),
            RangeReport(take: 2, track: "t1", end: 192_000, late: 1),
        ]
        let old = RangeReport(take: 1, track: "t1", end: 192_000, late: 1, losesReading: true)
        let new = [RangeReport(take: 1, track: "t1", end: 192_000)]

        let reports = (others + [old]).replacing(with: new, in: session)
        let afterUndo = [old].replacing(with: new, in: undone)

        // No placement gives the lost reading back, but an Undo of the take does.
        #expect(reports == others + [RangeReport(take: 1, track: "t1", end: 192_000, losesReading: true)])
        #expect(afterUndo == new)
    }

    @Test func aReportTakesThePlaceOfTheLateStartOfItsTakeAndTrack() {
        let take = TakeResult(take: 2, end: .requested, gaps: [:], lateStarts: ["t1", "t2"], secondCopy: nil)
        let reports = [RangeReport(take: 1, track: "t1", end: 1), RangeReport(take: 2, track: "t2", end: 1)]

        #expect(take.lateStarts(besides: reports) == ["t1"])
    }

    /// The user deletes the old audio that the take left, and then the clip of the take.
    @Test @MainActor func anEditTakesItsFactsAway() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 4_800, seconds: 1, dBFS: -60)
        let studio = try await Studio.open(fixture.package.url)
        var report = RangeReport(take: 1, track: "t1", end: 192_000, late: 4_800, oldAudio: 148_800..<192_000)
        #expect(studio.rangeReports == [report])

        try studio.edit(ripple: false) { s throws(SessionError) in try s.clear(148_800..<160_000, on: ["t1"]) }
        report.oldAudio = 160_000..<192_000
        #expect(studio.rangeReports == [report])

        // The audio from after the range comes to the time of the old audio.
        try studio.edit(ripple: true) { s throws(SessionError) in
            try s.rippleDelete(148_800..<192_000, on: ["t1"], naming: ["t1"])
        }
        report.oldAudio = nil
        #expect(studio.rangeReports == [report])

        try studio.edit(ripple: false) { s throws(SessionError) in try s.clear(96_000..<148_800, on: ["t1"]) }
        #expect(studio.rangeReports == [RangeReport(take: 1, track: "t1", end: 192_000)])
        await studio.settle()
    }

    /// Takes the pending take 1 back, so that only its anchor and its segments are left.
    private func takeBack(_ fixture: RangeTake) throws {
        _ = try finalizeTake(of: fixture.package.read(), in: fixture.package.url)
        try fixture.edit { try $0.setRecording(nil) }
    }
}
