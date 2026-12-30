import Foundation
import Testing

@testable import DirigibleCore

extension Session {
    /// Corrects the shown words `numbers` on `track` as the user types `text`.
    @discardableResult
    mutating func correct(_ numbers: [Int], on track: TrackID = "host", to text: String) throws -> [SpokenWord] {
        try correctWords(occurrences(numbers, on: track), to: CorrectedText(text))
    }

    /// The anchors of transcript 1 in `file`, each as "<number> <start> <end> <text>".
    func anchorRows(_ file: FileID) -> [String] {
        (transcripts[TranscriptID(1)]?.words?[file]?.all ?? []).map {
            "\($0.number) \($0.range.lowerBound) \($0.range.upperBound) \($0.text)"
        }
    }
}

/// The correction of transcript words with the same count of words (decision 0055, Correction; run correct-words, C1).
struct TranscriptCorrectTests {
    /// C1. File "h" plays under two clips of the host and under one of the guest. The correction names the word under
    /// clip "A" only.
    @Test func aCorrectedWordKeepsItsTimesUnderEachClip() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        try session.place(Clip(id: "B", file: "h", start: 200_000, offset: 0, length: 100_000), on: "host")
        try session.place(Clip(id: "G", file: "h", start: 50_000, offset: 0, length: 100_000), on: "guest")
        session.addWords(
            [(1, 10_000..<20_000, "a"), (2, 20_000..<30_000, "potcast,"), (3, 40_000..<50_000, "here")], file: "h")
        let before = session.words()

        let named = session.occurrences([2]).filter { $0.clip == "A" }
        let corrected = try session.correctWords(named, to: CorrectedText("podcast,"))

        #expect(corrected.map(\.occurrence) == named && corrected.map(\.text) == ["podcast,"])
        #expect(session.words().map(\.occurrence) == before.map(\.occurrence))
        #expect(session.words().map(\.range) == before.map(\.range))
        #expect(session.words().map(\.text) == before.map { $0.text == "potcast," ? "podcast," : $0.text })
        #expect(session.words().count { $0.text == "podcast," } == 3)
    }

    /// C1. The two files of a split stereo clip and their source file get the text, each at its own frames.
    @Test func aSplitStereoWordIsCorrectedInBothFiles() throws {
        var session = try splitStereoSession()

        try session.correct([2], on: session.tracks[3].id, to: "there")

        #expect(session.anchorRows("s") == ["1 600000 610000 over", "2 610000 620000 there"])
        #expect(session.anchorRows("s L") == ["1 480000 490000 over", "2 490000 500000 there"])
        #expect(session.anchorRows("s R") == ["1 480000 490000 over", "2 490000 500000 there"])
    }
}

/// A session with the stereo clip "S" over file "s" from file frame 600 000, split into "s L" and "s R". These files
/// start at file frame 120 000 of "s", because the split adds 480 000 frames before the clip. The left clip is on track
/// 3 and the right one on track 4, and transcript 1 has the words "over" and "their" in each file.
func splitStereoSession() throws -> Session {
    var session = try transcriptSession()
    try session.addFile(AudioFile(id: "s", path: "s.wav", layout: .stereo, length: 1_000_000))
    try session.addTrack("pair", name: "pair", layout: .stereo)
    try session.place(Clip(id: "S", file: "s", start: 0, offset: 600_000, length: 20_000), on: "pair")
    session.addWords([(1, 600_000..<610_000, "over"), (2, 610_000..<620_000, "their")], file: "s")
    let run = try #require(session.clipRuns(of: ["S"]).first)
    _ = try session.splitStereo([MonoPair(run: run, leftStem: "s L", rightStem: "s R")], names: ("L", "R"))
    return session
}
