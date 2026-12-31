import Testing

@testable import DirigibleCore

/// The other words that a cut of words removes (criterion C24 of run ui-polish-release-10).
struct WordsLostTests {
    /// The tracks "Host", "Guest", and "Producer" in this order, each with one clip over 100 s of its own file.
    static func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        for (track, name, file) in [("host", "Host", "h"), ("guest", "Guest", "g"), ("producer", "Producer", "p")] {
            try session.addTrack(TrackID(track), name: name, layout: .mono)
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: 4_800_000))
            try session.place(
                Clip(id: ClipID(file.uppercased()), file: FileID(file), start: 0, offset: 0, length: 4_800_000),
                on: TrackID(track))
        }
        return session
    }

    /// The host holds one word for 38.98 s. The middle of guest word 130 is the last frame of the cut, and the middle
    /// of word 131 is the first frame after it.
    @Test func aLongWordCountsTheWordsUnderIt() throws {
        var session = try Self.session()
        session.addWords([(1, 48_000..<1_919_040, "so")], file: "h")
        let early = (1...129).map { (number: Int) -> (Int, Range<Frames>, String) in
            let start = Frames(50_000 + 14_000 * number)
            return (number, start..<(start + 9_600), "w\(number)")
        }
        let edge: [(Int, Range<Frames>, String)] = [
            (130, 1_914_239..<1_923_839, "w130"), (131, 1_918_040..<1_920_040, "w131"),
        ]
        session.addWords(early + edge, file: "g", transcript: 2)
        let named = session.occurrences([1])
        var cut = session
        let ranges = try cut.cutWords(named)
        try #require(ranges == [48_000..<1_919_040])

        let lost = session.wordsLost(in: ranges, naming: Set(named), on: ["host"])

        #expect(lost.count == 130)
        #expect(lost.map(\.text) == (1...130).map { "w\($0)" })
        #expect(lost.allSatisfy { $0.track == "guest" })
        #expect(cut.words().map(\.text) == ["w131"], "the cut removes the words of the list and no other")
    }

    enum Case: CaseIterable {
        case followTrack, oneFileOnTwoTracks, secondTranscript, bleed, sameTextLater
    }

    /// The cut takes the host words "okay" and "right". The guest word "really" is lost in each case. Of the word that
    /// the case adds, only the same text at another time is lost too.
    @Test(arguments: Case.allCases) func wordsThatAreNotLostDoNotCount(added: Case) throws {
        var session = try Self.session()
        session.addWords([(1, 100_000..<200_000, "Okay,"), (2, 200_000..<300_000, "right")], file: "h")
        session.addWords([(1, 140_000..<150_000, "really")], file: "g", transcript: 2)
        var expected = ["really"]
        switch added {
        case .followTrack:
            session.addWords([(1, 160_000..<180_000, "song")], file: "p", transcript: 3)
            try session.setFollowTrack(true, tracks: ["producer"])
        case .oneFileOnTwoTracks:
            // The copy is 2.5 s late, so no word of it is under its own text.
            try session.setClips(
                [Clip(id: "copy", file: "h", start: 120_000, offset: 0, length: 1_000_000)], on: "producer")
        case .secondTranscript:
            session.addWords([(1, 100_000..<300_000, "all right")], file: "h", transcript: 3)
        case .bleed:
            session.addWords([(2, 110_000..<190_000, "okay")], file: "g", transcript: 2)
        case .sameTextLater:
            session.addWords([(2, 210_000..<260_000, "okay")], file: "g", transcript: 2)
            expected.append("okay")
        }

        let lost = session.wordsLost(
            in: [100_000..<300_000], naming: Set(session.occurrences([1, 2])), on: ["host"])

        #expect(lost.map(\.text) == expected)
    }

    /// The producer speaks first, and the guest is first in the order of the tracks.
    @Test(arguments: [
        (false, "Guest (4): yes and then we"), (true, "Guest (4): yes and then we; Producer (2): right so"),
    ])
    func theListHasTheCountFirst(producer: Bool, list: String) throws {
        var session = try Self.session()
        session.addWords([(1, 100_000..<200_000, "well")], file: "h")
        session.addWords(
            [
                (1, 120_000..<130_000, "yes"), (2, 130_000..<140_000, "and"), (3, 160_000..<170_000, "then"),
                (4, 170_000..<180_000, "we"),
            ], file: "g", transcript: 2)
        if producer {
            session.addWords(
                [(1, 110_000..<120_000, "right"), (2, 145_000..<155_000, "so")], file: "p", transcript: 3)
        }

        let lost = session.wordsLost(
            in: [100_000..<200_000], naming: Set(session.occurrences([1])), on: ["host"])

        #expect(session.wordList(lost) == list)
    }
}
