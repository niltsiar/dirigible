import Foundation
import Testing

@testable import DirigibleCore

/// The correction of all places of a phrase (decision 0055, All places; run correct-all-places, C3 to C6).
struct CorrectAllTests {
    /// Clip "H" of the host with the words of `words` in transcript 1.
    private func session(_ words: [(Int, Range<Frames>, String)]) throws -> Session {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 500_000), on: "host")
        session.addWords(words, file: "h")
        return session
    }

    private func texts(_ session: Session) -> [String] { session.words().map(\.text) }

    /// The host and the guest have a transcript each.
    @Test func aNameOfTwoTracksChangesInEachPlace() throws {
        var session = try session([
            (1, 0..<10_000, "Cloud,"), (2, 10_000..<20_000, "the"), (3, 30_000..<40_000, "cloud."),
        ])
        try session.place(Clip(id: "G", file: "g", start: 100_000, offset: 0, length: 90_000), on: "guest")
        session.addWords([(1, 0..<12_000, "cloud?"), (2, 20_000..<30_000, "clouds")], file: "g", transcript: 2)
        let tracks = session.tracks

        let result = session.correctAll("cloud", to: try CorrectedText("Claude Code"))

        #expect(result.corrected == 3 && result.staying.isEmpty)
        #expect(session.words(on: ["host"]).map(\.text) == ["Claude", "Code,", "the", "Claude", "Code."])
        #expect(session.words(on: ["guest"]).map(\.text) == ["Claude", "Code?", "clouds"])
        #expect(
            session.words().filter { ["the", "clouds"].contains($0.text) }.map(\.range)
                == [10_000..<20_000, 120_000..<130_000])
        #expect(session.tracks == tracks)
    }

    @Test func aWordUnderTwoClipsIsOnePlace() throws {
        var session = try session([(1, 0..<10_000, "cloud"), (2, 10_000..<20_000, "is")])
        try session.place(Clip(id: "G", file: "h", start: 200_000, offset: 0, length: 100_000), on: "guest")

        #expect(session.correctAll("cloud", to: try CorrectedText("Claude Code")).corrected == 1)

        #expect(texts(session) == ["Claude", "Code", "is", "Claude", "Code", "is"])
    }

    @Test func aCueWithTwoPlacesChangesBoth() throws {
        let before = try session([
            (1, 0..<30_000, "So cloud is not Cloud, and"), (2, 30_000..<60_000, "cloud is a name."),
        ])
        let typed = try CorrectedText("Claude Code")
        var all = before
        #expect(all.correctAll("cloud", to: typed).corrected == 3)
        #expect(
            all.anchorRows("h") == [
                "1 0 30000 So Claude Code is not Claude Code, and", "2 30000 60000 Claude Code is a name.",
            ])

        for (index, want) in ["So Claude Code is not Cloud, and", "So cloud is not Claude Code, and"].enumerated() {
            var one = before
            let id = before.correctionPlaces(of: "cloud", to: typed)[index].place.id
            #expect(one.correctAll("cloud", to: typed, only: [id]).corrected == 1)
            #expect(texts(one) == [want, "cloud is a name."])
        }
    }

    /// The second place goes over the two cues, so it can change only with the same count of words.
    @Test func aPlaceOverTwoCuesStaysAndThePlaceBesideItChanges() throws {
        let before = try session([
            (1, 0..<30_000, "A pod cast and a pod"), (2, 30_000..<60_000, "cast, that is all"),
        ])
        var joined = before
        let result = joined.correctAll("pod cast", to: try CorrectedText("podcast"))
        #expect(result.corrected == 1 && result.staying.map(\.reason) == [.correctionCrossesBorder])
        #expect(texts(joined) == ["A podcast and a pod", "cast, that is all"])

        var same = before
        #expect(same.correctAll("pod cast", to: try CorrectedText("pot roast")).corrected == 2)
        #expect(texts(same) == ["A pot roast and a pot", "roast, that is all"])
    }

    @Test func onlyThePlacesOfTheSetChange() throws {
        var session = try session((1...12).map { ($0, Frames($0 * 1_000)..<Frames($0 * 1_000 + 900), "cloud") })
        let typed = try CorrectedText("Claude")
        let ids = session.correctionPlaces(of: "cloud", to: typed).map(\.place.id)
        try #require(Set(ids).count == 12)

        let result = session.correctAll("cloud", to: typed, only: Set(ids).subtracting([ids[2], ids[7]]))

        #expect(result.corrected == 10 && result.staying.isEmpty)
        #expect(texts(session) == (1...12).map { [3, 8].contains($0) ? "cloud" : "Claude" })
        #expect(session.correctAll("cloud", to: typed, only: []).corrected == 0)
    }

    /// The clips "A", "B", and "D" each play one "cloud". After the set is made, one edit changes the word of "A" to
    /// another case, one splits "B" before its word, one adds a word, and one moves "D".
    @Test func aPlaceThatAnotherEditChangedStays() throws {
        var session = try transcriptSession()
        for (index, id) in (["A", "B", "D"] as [ClipID]).enumerated() {
            let start = Frames(index * 100_000)
            try session.place(Clip(id: id, file: "h", start: start, offset: start, length: 100_000), on: "host")
        }
        session.addWords(
            [(1, 50_000..<60_000, "cloud"), (2, 150_000..<160_000, "cloud"), (3, 250_000..<260_000, "cloud")],
            file: "h")
        let typed = try CorrectedText("Claude")
        let ids = Set(session.correctionPlaces(of: "cloud", to: typed).map(\.place.id))

        try session.correct([1], to: "Cloud")
        _ = try session.split("B", at: 120_000)
        try session.place(Clip(id: "G", file: "g", start: 0, offset: 0, length: 90_000), on: "guest")
        session.addWords([(9, 0..<10_000, "cloud")], file: "g")
        try session.move("D", to: "host", start: 400_000)
        let result = session.correctAll("cloud", to: typed, only: ids)

        #expect(result.corrected == 1 && result.staying.isEmpty)
        #expect(session.words(on: ["host"]).map(\.text) == ["Cloud", "cloud", "Claude"])
        #expect(session.words(on: ["guest"]).map(\.text) == ["cloud"])
    }

    /// The clips "A" and "B" play on in the file, with the cut between "pod" and "cast".
    @Test func aPlaceAcrossACutStaysAndTheOthersChange() throws {
        var before = try transcriptSession()
        try before.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 20_000), on: "host")
        try before.place(Clip(id: "B", file: "h", start: 20_000, offset: 20_000, length: 80_000), on: "host")
        before.addWords(
            [
                (1, 10_000..<20_000, "Pod"), (2, 20_000..<30_000, "cast."), (3, 40_000..<50_000, "pod"),
                (4, 50_000..<60_000, "cast"),
            ], file: "h")
        var joined = before
        let result = joined.correctAll("pod cast", to: try CorrectedText("podcast"))
        #expect(result.corrected == 1 && result.staying.map(\.reason) == [.correctionCrossesBorder])
        #expect(result.staying.map(\.place.text) == ["Pod cast."])
        #expect(texts(joined) == ["Pod", "cast.", "podcast"])
        #expect(
            before.correctionPlaces(of: "pod cast", to: try CorrectedText("podcast")).map(\.reason)
                == [.correctionCrossesBorder, nil])

        var same = before
        #expect(same.correctAll("pod cast", to: try CorrectedText("pot roast")).corrected == 2)
        #expect(texts(same) == ["Pot", "roast.", "pot", "roast"])
    }

    /// The first word has one frame, and the second one has a frame for each new word.
    @Test func aPlaceWithNoRoomStays() throws {
        var session = try session([(1, 0..<1, "alot"), (2, 10..<12, "alot")])
        let result = session.correctAll("alot", to: try CorrectedText("al ot"))
        #expect(result.corrected == 1 && result.staying.map(\.reason) == [.noRoomForWords])
        #expect(texts(session) == ["alot", "al", "ot"])
    }

    /// Transcript 2 has a word between the two words of transcript 1.
    @Test func aPlaceOfTwoTranscriptsStays() throws {
        var session = try session([(1, 0..<10_000, "pod"), (2, 20_000..<30_000, "pod")])
        session.addWords([(1, 10_000..<20_000, "cast")], file: "h", transcript: 2)
        let result = session.correctAll("pod cast", to: try CorrectedText("pot roast"))
        #expect(result.corrected == 0 && result.staying.map(\.reason) == [.wordsNotTogether])
        #expect(texts(session) == ["pod", "cast", "pod"])
    }

    @Test func aControlCharacterChangesNothing() throws {
        let session = try session([(1, 0..<10_000, "cloud")])
        var edited = session
        #expect(throws: SessionError.invalidText("Cla\u{7}ude")) {
            _ = edited.correctAll("cloud", to: try CorrectedText("Cla\u{7}ude"))
        }
        #expect(edited == session)
        #expect(edited.correctAll("cloud", to: try CorrectedText("Claude")).corrected == 1)
    }

    /// Two calls are one undo entry at most. "so so" to "so" is out, because its new text makes the old one again.
    @Test func theSameCallAgainChangesNothing() throws {
        var random = SeededGenerator(seed: 55)
        let texts =
            PlaceCases.all.filter { $0.old != "so so" }.map { ($0.text, $0.old, $0.new) }
            + (0..<2_000).map { _ in PlaceCases.random(&random) }.filter { !PlaceCases.rebuilds($0.old, from: $0.new) }
        var changed = 0
        for (text, old, new) in texts {
            let (session, typed) = (try phraseSession(text), try CorrectedText(new))
            let want = session.hostText(with: session.places(of: old, to: typed))
            var history = History(session)
            let first = history.edit { $0.correctAll(old, to: typed) }
            let once = history.session
            #expect(once.hostText == want && first.staying.isEmpty, "\(old) to \(new) | \(text) | \(once.hostText)")
            let second = history.edit { $0.correctAll(old, to: typed) }
            let same = history.session == once
            #expect(same && second.corrected == 0, "\(old) to \(new) | \(text) | \(history.session.hostText)")
            if history.canUndo { try history.undo() }
            let back = history.session == session
            #expect(back && !history.canUndo, "\(old) to \(new) | \(text)")
            changed += first.corrected
        }
        #expect(changed > 1_000, "\(changed) places changed")
    }

    /// Units 3 to 5 were skipped at the import, so audio of no word is between the two places.
    @Test(arguments: ["podcast", "my podcast"]) func aCutOfTwoPlacesKeepsTheAudioBetween(new: String) throws {
        var session = try session([
            (1, 10_000..<20_000, "pod"), (2, 20_000..<30_000, "cast"), (6, 60_000..<70_000, "pod"),
            (7, 70_000..<80_000, "cast"),
        ])
        #expect(session.correctAll("pod cast", to: try CorrectedText(new)).corrected == 2)
        #expect(texts(session).joined(separator: " ") == new + " " + new)
        let numbers = session.words().map(\.occurrence.word.number)
        #expect(Set(numbers).count == numbers.count, "\(numbers)")
        #expect(try session.cutWords(session.words().map(\.occurrence)) == [10_000..<30_000, 60_000..<80_000])
    }

    @Test func theCorrectedPlacesSurviveASaveAndOneUndo() throws {
        let before = try session([
            (1, 0..<10_000, "Cloud,"), (2, 10_000..<20_000, "the"), (3, 30_000..<40_000, "cloud"),
        ])
        var history = History(before)
        let typed = try CorrectedText("Claude Code")
        let result = history.edit { $0.correctAll("cloud", to: typed) }

        let opened = try history.session.reopened()
        #expect(result.corrected == 2)
        #expect(texts(opened) == ["Claude", "Code,", "the", "Claude", "Code"])
        #expect(opened.words() == history.session.words())
        try history.undo()
        let back = history.session == before
        #expect(back && !history.canUndo)
    }
}
