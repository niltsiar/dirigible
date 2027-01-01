import Foundation
import Testing

@testable import DirigibleCore

/// The places of a phrase and their new text (decision 0055, All places; run correct-all-places, C1 and C2).
struct CorrectPlacesTests {
    /// The text and the word numbers of each place of `phrase`, with a new text that no place has.
    private func places(of phrase: String, in session: Session) throws -> [String] {
        session.places(of: phrase, to: try CorrectedText("zz")).map { place in
            "\(place.text) \(place.words.map(\.occurrence.word.number))"
        }
    }

    @Test(arguments: [
        ("gente", "el agente y la gente", ["gente [5]"]),
        ("C", "C y C# y .NET", ["C [1]"]),
        ("net", ".NET y net", ["net [3]"]),
        ("ano", "un año, un ano", ["ano [4]"]),
        ("cloud", "Cloud, \"cloud\" «Cloud». Cloud's", ["Cloud, [1]", "\"cloud\" [2]", "«Cloud». [3]"]),
        ("no no", "no no no", ["no no [1, 2]"]),
        ("so so", "so - so, so", ["so - so, [1, 2, 3]"]),
        ("tom jerry", "Tom & Jerry, Tom Jerry", ["Tom Jerry [4, 5]"]),
        ("&", "A & B", []), ("+", "A + B", []), ("", "A B", []), ("...", "A ... B", []),
    ]) func aPartOfAWordIsNoPlace(phrase: String, text: String, want: [String]) throws {
        #expect(try places(of: phrase, in: phraseSession(text)) == want)
    }

    @Test func anAccentInItsTwoFormsIsOneAccent() throws {
        #expect(try places(of: "papa\u{301}", in: phraseSession("papa pap\u{e1}")) == ["pap\u{e1} [2]"])
    }

    @Test func aPhraseInACueAndOverTwoCuesIsAPlace() throws {
        var session = try phraseSession("")
        session.transcripts = [:]
        session.addWords(
            [(1, 0..<9_000, "We use Claude Code. And claude"), (2, 9_000..<20_000, "code, all day")], file: "h")

        let places = session.places(of: "claude code", to: try CorrectedText("Zed"))

        #expect(places.map(\.text) == ["Claude Code.", "claude code,"])
        #expect(places.map(\.newText) == ["Zed.", "Zed,"])
        #expect(places.map(\.parts) == [2..<4, 5..<7])
        #expect(places.map(\.range) == [0..<9_000, 0..<20_000])
    }

    /// File "h" shows under the host clip at 300 000 and, later in the list of tracks but earlier in time, under the
    /// guest clip at 100 000. Word 7 is only on the guest file.
    @Test func aWordUnderTwoClipsIsOnePlaceAtItsFirstTime() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 300_000, offset: 0, length: 50_000), on: "host")
        try session.place(Clip(id: "G", file: "h", start: 100_000, offset: 0, length: 50_000), on: "guest")
        try session.place(Clip(id: "L", file: "g", start: 400_000, offset: 0, length: 50_000), on: "guest")
        session.addWords([(1, 0..<10_000, "cloud"), (2, 10_000..<20_000, "is")], file: "h")
        session.addWords([(7, 0..<10_000, "Cloud?")], file: "g")

        let places = session.places(of: "cloud", to: try CorrectedText("Claude"))

        #expect(
            places.map(\.id.occurrences) == [
                session.occurrences([1], on: "guest"), session.occurrences([7], on: "guest"),
            ])
        #expect(places.map(\.track) == ["guest", "guest"])
        #expect(places.map(\.range) == [100_000..<110_000, 400_000..<410_000])
    }

    @Test(arguments: PlaceCases.all)
    func thePlaceKeepsItsMarksAndItsCase(text: String, old: String, new: String, want: String) throws {
        for asCue in [false, true] {
            let session = try phraseSession(text, asCue: asCue)
            let places = session.places(of: old, to: try CorrectedText(new))
            #expect(session.hostText(with: places) == want, "as a cue: \(asCue)")
            #expect(places.allSatisfy { $0.text != $0.newText }, "a place with an equal result does not count")
        }
    }

    /// `words(matching:)` lists the place too, so an agent that reads the list first sees each word that changes.
    @Test(arguments: PlaceCases.marksOfOtherScripts) func aMarkOfAnotherScriptIsNoPartOfAWord(mark: String) throws {
        let session = try phraseSession("cloud\(mark) es \(mark)Cloud")
        let places = session.places(of: "cloud", to: try CorrectedText("Claude"))
        #expect(session.hostText(with: places) == "Claude\(mark) es \(mark)Claude")
        #expect(session.words(matching: "cloud").map(\.occurrence) == places.flatMap(\.words).map(\.occurrence))
    }

    /// Two times gives the result of one time, and the loose match of `words(matching:)` lists each word of a place.
    @Test func twoTimesGivesTheResultOfOneTime() throws {
        var random = SeededGenerator(seed: 180)
        var changed = 0
        for _ in 0..<2_000 {
            let (text, old, new) = PlaceCases.random(&random)
            let (session, typed) = (try phraseSession(text), try CorrectedText(new))
            let places = session.places(of: old, to: typed)
            let once = session.hostText(with: places)
            changed += places.isEmpty ? 0 : 1

            let listed = Set(session.words(matching: old).map(\.occurrence))
            let missing = places.flatMap(\.words).filter {
                !Session.searchWords($0.text).isEmpty && !listed.contains($0.occurrence)
            }
            #expect(missing.isEmpty, "\(old) in \(text): \(missing.map(\.text))")
            guard !PlaceCases.rebuilds(old, from: new) else { continue }
            let again = try phraseSession(once).places(of: old, to: typed)
            #expect(again.isEmpty, "\(old) to \(new) | \(text) | \(once) | \(again.map(\.newText))")
        }
        #expect(changed > 800, "\(changed) of 2000 texts changed")
    }
}
