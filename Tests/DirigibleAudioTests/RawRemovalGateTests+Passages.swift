import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Decision 0090: the raw cleanup and the capture of a reading (criterion C21 of run
/// `2026-12-31-record-over-range`).
extension RawRemovalGateTests {
    /// Both segments pass the gate, and no clip of a track plays one. The old reading of a passage plays the
    /// first, so only its CAF goes.
    @Test func aCaptureOfAReadingIsPlaced() throws {
        let (package, finalized) = try Self.twoClockTake(bows: (0, 0))
        var session = finalized
        let played = try #require(session.clip("take1-1-1")?.clip)
        try session.removeClips(["take1-1-1", "take1-2-1"])
        #expect(
            rawCaptures(of: session, in: package.url) == [Self.first: .notPlaced, Self.second: .notPlaced],
            "control: no passage")
        try session.addFile(AudioFile(id: "n", path: "n.wav", layout: .mono, length: 100))
        let old = Clip(id: played.id, file: played.file, start: 0, offset: played.offset, length: played.length)
        let new = Clip(id: "n", file: "n", start: 0, offset: 0, length: 100)
        session.passages = [
            try Passage(
                id: "take-2-1", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: old.length, clips: [old]), Reading(number: 2, length: 100, clips: [new]),
                ], files: session.files)
        ]

        let verdicts = rawCaptures(of: session, in: package.url)
        removeRecordedRawCaptures(of: session, in: package.url) {
            Issue.record("a removal fault")
            return .disabled
        }

        #expect(verdicts[Self.first] == .removable, "the capture of the reading")
        #expect(verdicts[Self.second] == .notPlaced, "the capture that nothing uses")
        let kept = try FileManager.default.contentsOfDirectory(atPath: package.capture.path)
            .filter { $0.hasSuffix(".caf") }
        #expect(kept == ["take1-2-1.caf"])
    }
}
