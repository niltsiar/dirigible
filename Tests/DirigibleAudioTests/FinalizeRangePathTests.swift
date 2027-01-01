import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Each way to the end of a take gives the same clips, gains, and passage for a take over a range: 3 s of audio from the
/// take start over 2 s of the timeline.
@MainActor
struct FinalizeRangePathTests {
    enum Path: String, CaseIterable, CustomTestStringConvertible {
        case stop, retry, recovery
        /// The process died between the WAV and the save, so the recovery finds the WAV and the anchor.
        case secondFinalize
        var testDescription: String { rawValue }
    }

    @Test(arguments: Path.allCases)
    func eachPathEndsTheTakeAtTheEndOfItsRange(path: Path) async throws {
        let fixture = try RangeTake(pending: path != .stop)
        let url = fixture.package.url
        let quiet = try #require(Gain(dB: -6))
        try fixture.edit { try $0.setGains(["old-t1": quiet]) }
        if path != .stop { try fixture.segment(at: 0, seconds: 3) }
        if path == .retry {
            FileManager.default.createFile(atPath: url.appending(path: "recovery-attempt").path, contents: nil)
        }
        if path == .secondFinalize { _ = try finalizeTake(of: fixture.package.read(), in: url) }

        let studio = try await Studio.open(url)
        switch path {
        case .stop: try await record(studio)
        case .retry:
            try #require(studio.pendingTake != nil)
            try await studio.retryFinalize()
        case .recovery, .secondFinalize: break
        }

        #expect(try fixture.package.read().recording == nil)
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
