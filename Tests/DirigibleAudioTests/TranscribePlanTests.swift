import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The tracks of a Transcribe All Tracks job (decision 0065 D5).
struct TranscribePlanTests {
    /// C11: `words` and `both` have words, `muted` and `both` are muted, and `empty` is muted with no clip.
    @Test func thePlanLeavesOutATrackForEachReason() throws {
        let package = try MixPackage()
        for id in ["words", "muted", "free", "both"] {
            try package.addFile(FileID(id), channels: [ExportTests.tone(frames: 48_000)])
            try package.addTrack(TrackID(id), clip: ClipID(id), file: FileID(id), start: 0, offset: 0, length: 48_000)
        }
        try package.session.addTrack("empty", name: "empty", layout: .mono)
        let cue = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
        for id: TrackID in ["words", "both"] {
            _ = try package.session.importTranscript(cue, name: "import", track: id, at: 0)
        }
        try package.session.setMuted(true, tracks: ["muted", "both", "empty"])
        let unheard = [
            SkippedTrack(track: "muted", reason: .unheard), SkippedTrack(track: "both", reason: .unheard),
        ]
        let empty = SkippedTrack(track: "empty", reason: .noClip)

        let keep = TranscribePlan(package.session, replace: false)
        #expect(keep.tracks == ["free"] && keep.replacing.isEmpty)
        #expect(keep.skipped == [SkippedTrack(track: "words", reason: .hasWords)] + unheard + [empty])

        let replace = TranscribePlan(package.session, replace: true)
        #expect(replace.tracks == ["words", "free"] && replace.replacing == ["words"])
        #expect(replace.skipped == unheard + [empty])

        try package.session.setSoloed(true, tracks: ["free"])
        let solo = TranscribePlan(package.session, replace: true)
        #expect(solo.tracks == ["free"] && solo.replacing.isEmpty)
        #expect(solo.skipped == [SkippedTrack(track: "words", reason: .unheard)] + unheard + [empty])
    }
}
