import Foundation
import Testing

@testable import DirigibleCore

/// The words of a transcription job in file frames (decision 0065 D4; run whisper-in-app, criteria
/// C21 and C25).
struct SessionFileWordsTests {
    func words(_ list: [(FileID, Range<Frames>, String)], read: [FileID: [Range<Frames>]]) throws -> FileWords {
        FileWords(try list.map { try #require(FileWords.Word(file: $0.0, range: $0.1, text: $0.2)) }, read: read)
    }

    /// The texts that transcript 1, the old one, still has in `file`.
    func kept(_ session: Session, _ file: FileID) -> [String]? {
        session.transcripts[TranscriptID(1)]?.words?[file]?.all.map(\.text)
    }

    /// Run transcribe-all, criterion C1. One recording plays by turns on two tracks, and the second job reads only
    /// the turns of the guest.
    @Test func aSecondTrackOfOneRecordingKeepsTheWordsOfTheFirst() throws {
        var session = try transcriptSession()
        let turns: [(TrackID, Range<Frames>, String)] = [
            ("host", 0..<100_000, "one"), ("guest", 100_000..<200_000, "two"), ("host", 200_000..<300_000, "three"),
            ("guest", 300_000..<400_000, "four"), ("host", 400_000..<500_000, "five"),
        ]
        for (track, range, text) in turns {
            let start = range.lowerBound
            let clip = Clip(id: ClipID(text), file: "h", start: start, offset: start, length: 100_000)
            try session.place(clip, on: track)
        }
        for track in ["host", "guest"] as [TrackID] {
            let own = turns.filter { $0.0 == track }
            let spoken = own.map { turn -> (FileID, Range<Frames>, String) in
                ("h", (turn.1.lowerBound + 40_000)..<(turn.1.lowerBound + 48_000), turn.2)
            }
            try session.addTranscript(
                try words(spoken, read: ["h": own.map { $0.1 }]), name: track.rawValue, derived: [])
        }

        #expect(session.words(on: ["host"]).map(\.text) == ["one", "three", "five"])
        #expect(session.words(on: ["guest"]).map(\.text) == ["two", "four"])
    }

    /// Run transcribe-all, criterion C2. The word "between" goes when no clip plays it. A clip of the file or of its
    /// rendered file keeps it. No clip plays "before", which is before the first frame that the job read.
    @Test(arguments: [nil, "h", "r"] as [FileID?])
    func aHiddenWordBetweenTwoReadsGoes(played: FileID?) throws {
        var session = try transcriptSession()
        let origin = RenderOrigin(
            source: "h", offset: 100_000, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: 50_000, origin: origin))
        if let played {
            let clip = Clip(id: "G", file: played, start: 0, offset: played == "h" ? 100_000 : 0, length: 50_000)
            try session.place(clip, on: "guest")
        }
        session.addWords([(1, 10_000..<20_000, "before"), (2, 120_000..<130_000, "between")], file: "h")
        try session.addTranscript(
            try words([("h", 60_000..<70_000, "new")], read: ["h": [50_000..<100_000, 200_000..<300_000]]), name: "t",
            derived: [])

        #expect(kept(session, "h") == (played == nil ? ["before"] : ["before", "between"]))
    }

    /// The derived file plays 200 000 ..< 800 000 of the source. So the job read 0 ..< 100 000 and
    /// 300 000 ..< 400 000 of it, and a clip plays 150 000 ..< 250 000 between them.
    @Test func aDerivedFileKeepsTheWordsOfAnotherTrack() throws {
        var session = try transcriptSession()
        try session.addFile(AudioFile(id: "d", path: "d.wav", layout: .mono, length: 600_000))
        try session.place(Clip(id: "D", file: "d", start: 0, offset: 150_000, length: 100_000), on: "guest")
        let old: [(Int, Range<Frames>, String)] = [
            (1, 10_000..<20_000, "read"), (2, 120_000..<130_000, "hidden"), (3, 200_000..<210_000, "played"),
            (4, 350_000..<360_000, "read too"), (5, 450_000..<460_000, "after"),
        ]
        session.addWords(old, file: "d")
        try session.addTranscript(
            try words([("h", 250_000..<260_000, "new")], read: ["h": [100_000..<300_000, 500_000..<600_000]]),
            name: "t", derived: [("h", "d", 200_000..<800_000)])

        #expect(kept(session, "d") == ["played", "after"])
    }

    /// Decision 0057 D11. A word of a rendered file goes to the root, in root frames, and shows
    /// under a clip of the rendered file. A derived entry of a rendered file copies nothing: the
    /// root holds its words. The old words of the root go in the root frames that the job read.
    @Test func wordsOfARenderedFileAnchorToItsRoot() throws {
        var session = try transcriptSession()
        session.addWords([(1, 40_000..<45_000, "before"), (2, 140_000..<145_000, "old")], file: "h")
        let origin = RenderOrigin(
            source: "h", offset: 100_000, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: 50_000, origin: origin))
        try session.place(Clip(id: "R", file: "r", start: 0, offset: 0, length: 50_000), on: "host")
        let report = try session.addTranscript(
            try words([("r", 1_000..<2_000, "hola")], read: ["r": [0..<50_000]]), name: "t",
            derived: [("h", "r", 100_000..<150_000)])

        let id = try #require(report.id)
        #expect(
            session.transcripts[id]?.words?["h"]?.all == [Anchor(number: 1, range: 101_000..<102_000, text: "hola")])
        #expect(session.transcripts[id]?.words?["r"] == nil)
        #expect(session.words().map(\.range) == [1_000..<2_000])
        #expect(kept(session, "h") == ["before"])
    }

    /// The first and the last word are at one edge of a pause in the old transcript, and at the other edge in the new
    /// one. The old word in the middle has no new word near it.
    @Test func theOldWordsAtTheOtherEdgeOfAPauseGo() throws {
        var session = try transcriptSession()
        let old: [(Int, Range<Frames>, String)] = [
            (1, 10_000..<20_000, "first"), (2, 500_000..<510_000, "middle"), (3, 980_000..<990_000, "last"),
        ]
        session.addWords(old, file: "h")
        try session.addTranscript(
            try words(
                [("h", 200_000..<210_000, "first"), ("h", 800_000..<810_000, "last")], read: ["h": [0..<1_000_000]]),
            name: "t", derived: [])

        #expect(session.transcripts.keys.map(\.number) == [2])
    }

    /// The clips of the track play three parts of the file, in no order. The words outside them stay, and the words
    /// between them go, so a transcription after a cut leaves no transcript with only words of the audio that the cut removed.
    @Test func aTranscriptionOfAPartKeepsTheWordsOutsideIt() throws {
        var session = try transcriptSession()
        let starts = [180_000, 200_000, 450_000, 690_000, 700_000]
        let old: [(Int, Range<Frames>, String)] = starts.enumerated().map { index, start in
            (index + 1, Frames(start)..<Frames(start + 8_000), "\(start)")
        }
        session.addWords(old, file: "h")
        try session.addTranscript(
            try words(
                [("h", 250_000..<260_000, "new")],
                read: ["h": [600_000..<700_000, 200_000..<300_000, 400_000..<440_000]]), name: "t", derived: [])

        #expect(kept(session, "h") == ["180000", "700000"])
    }

    /// The derived file plays 200 000 ..< 800 000 of the source, and the job read up to 500 000, so frame 300 000 of
    /// the derived file is the end of the range.
    @Test func theRangeThatTheJobReadMovesToADerivedFile() throws {
        var session = try transcriptSession()
        try session.addFile(AudioFile(id: "d", path: "d.wav", layout: .mono, length: 600_000))
        let old: [(Int, Range<Frames>, String)] = [
            (1, 10_000..<20_000, "start"), (2, 290_000..<298_000, "end"), (3, 310_000..<320_000, "after"),
        ]
        session.addWords(old, file: "d")
        try session.addTranscript(
            try words([("h", 400_000..<410_000, "new")], read: ["h": [0..<500_000]]), name: "t",
            derived: [("h", "d", 200_000..<800_000)])

        #expect(kept(session, "d") == ["after"])
    }

    /// The old word has its midpoint before the range that the job read, and it holds the midpoint of the new word, in
    /// the file and in its derived file.
    @Test func aLongOldWordGoesFromADerivedFileToo() throws {
        var session = try transcriptSession()
        try session.addFile(AudioFile(id: "d", path: "d.wav", layout: .mono, length: 1_000_000))
        for file in ["h", "d"] as [FileID] { session.addWords([(1, 0..<300_000, "old")], file: file) }
        let report = try session.addTranscript(
            try words([("h", 290_000..<300_000, "new")], read: ["h": [280_000..<300_000]]), name: "t",
            derived: [("h", "d", 0..<1_000_000)])

        let id = try #require(report.id)
        #expect(session.transcripts.count == 1)
        #expect(session.transcripts[id]?.words?["d"]?.all.map(\.text) == ["new"])
    }
}
