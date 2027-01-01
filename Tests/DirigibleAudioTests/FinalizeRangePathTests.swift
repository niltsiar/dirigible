import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Each way to the timeline gives the same clips, gains, and passage for a take over a range: 3 s of audio from the
/// take start over 2 s of the timeline.
@MainActor
struct FinalizeRangePathTests {
    enum Path: String, CaseIterable, CustomTestStringConvertible {
        case stop, retry, recovery
        /// The process died between the WAV and the save, so the recovery finds the WAV and the anchor.
        case secondFinalize
        /// The user undoes the take, and then places its segment at the recorded time.
        case placement
        var testDescription: String { rawValue }
    }

    /// The studio with the take on the timeline. `edit` changes the session of before the take.
    private func studio(
        _ path: Path, _ fixture: RangeTake, edit: (inout Session) throws -> Void
    ) async throws -> Studio {
        let url = fixture.package.url
        try fixture.edit(edit)
        if path != .stop { try fixture.segment(at: 0, seconds: 3) }
        if path == .retry {
            FileManager.default.createFile(atPath: url.appending(path: "recovery-attempt").path, contents: nil)
        }
        if path == .secondFinalize || path == .placement {
            _ = try finalizeTake(of: fixture.package.read(), in: url)
        }
        if path == .placement { try fixture.edit { try $0.setRecording(nil) } }

        let studio = try await Studio.open(url)
        switch path {
        case .stop: try await record(studio)
        case .retry:
            try #require(studio.pendingTake != nil)
            try await studio.retryFinalize()
        case .recovery, .secondFinalize: break
        case .placement:
            studio.environment = .test(TestHAL([]))
            _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1))
        }
        #expect(try fixture.package.read().recording == nil)
        return studio
    }

    @Test(arguments: Path.allCases)
    func eachPathEndsTheTakeAtTheEndOfItsRange(path: Path) async throws {
        let quiet = try #require(Gain(dB: -6))

        let studio = try await studio(path, RangeTake(pending: path != .stop)) { try $0.setGains(["old-t1": quiet]) }

        #expect(
            RangeTake.lane(studio.session) == [
                RangeTake.old(0..<96_000, gain: quiet),
                RangeTake.take(length: 96_000, gain: quiet, crossfades: FinalizeRangeTests.atEnd),
                RangeTake.old(192_000..<480_000, gain: quiet, crossfades: FinalizeRangeTests.atStart),
            ])
        let old = Clip(id: "old-t1", file: "old", start: 0, offset: 96_000, length: 96_000, gain: quiet)
        let new = RangeTake.take(start: 0, length: 96_000, gain: quiet)
        #expect(
            try studio.session.passages == [
                Passage(
                    id: "take-1-1", layout: .mono, playing: 2,
                    readings: [
                        Reading(number: 1, length: 96_000, clips: [old]),
                        Reading(number: 2, length: 96_000, clips: [new]),
                    ], files: studio.session.files)
            ])
        // The level of the stop brings the 400 ms after the range over the limit of speech. No other path levels.
        #expect(
            studio.rangeReports == [
                RangeReport(
                    take: 1, track: "t1", end: 192_000, speechAfterEnd: path == .stop ? "take1-1-1" : nil)
            ])
    }

    /// The passage in the range has the highest number of the file format, so it cannot get one more reading.
    @Test(arguments: Path.allCases) func aRefusedReadingKeepsTheTakeAndNamesItsTrack(path: Path) async throws {
        let fixture = try RangeTake(pending: path != .stop)
        try fixture.addRecentBackup()

        let studio = try await studio(path, fixture) {
            try RangeTake.addPassage(96_000..<192_000, playing: Reading.numbers.upperBound, to: &$0)
        }

        #expect(studio.rangeReports.filter(\.losesReading).map(\.track) == ["t1"])
        let lane = try #require(studio.session.track("t1")).clips
        #expect(lane.map(\.file) == ["old", "take1-1-1", "old"])
        #expect(lane.map(\.range) == [0..<96_000, 96_000..<192_000, 192_000..<480_000])
        #expect(lane.allSatisfy { $0.link == nil } && studio.session.passages.isEmpty)
        #expect(studio.pendingTake == nil && studio.takeError == nil)
        #expect(fixture.backups().contains { $0.passages.map(\.id) == ["p"] })
    }

    /// An Undo gives a session with no clip of the take, as File > Revert To does.
    @Test func theReportGoesWithTheTakeAndComesBack() async throws {
        let studio = try await studio(.stop, RangeTake(pending: false)) {
            try RangeTake.addPassage(96_000..<192_000, playing: Reading.numbers.upperBound, to: &$0)
        }
        try #require(studio.rangeReports.map(\.losesReading) == [true])

        try studio.undo()
        #expect(studio.rangeReports == [RangeReport(take: 1, track: "t1", end: 192_000)])

        try studio.redo()
        #expect(studio.rangeReports.map(\.losesReading) == [true])
    }

    /// Records the take, and takes back the level of the stop, which no other path has (decision 0031).
    private func record(_ studio: Studio) async throws {
        let hal = TestHAL([usbMic])
        studio.environment = .test(hal)
        _ = try await studio.startTake(
            armed: ["t1"], devices: [usbMic], playhead: 96_000, range: RangeTake.range, hostTimeNanos: takeStart)
        let input = SyntheticInput(hal, usbMic.uid)
        input.play(records(tone([(3, -30)], layout: .mono), layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        try await studio.stopRecording()
        try #require(studio.undoName == .autoLevel)
        try studio.undo()
    }
}
