import Foundation
import Testing

@testable import DirigibleCore

/// `Session.correctAll` against one `correctWords` for each place (run correct-all-places, C3).
struct CorrectAllRandomTests {
    private struct Shown: Hashable {
        let text: String
        let range: Range<Frames>
        let clip: ClipID
    }

    private static let vocabulary = [
        "cloud", "Cloud,", "cloud.", "code", "Code!", "is", "a", "a", "-", "Cloud", "\"cloud\"",
    ]
    private static let phrases = [
        ("cloud", "Claude"), ("cloud", "Claude Code"), ("cloud code", "Zed"), ("cloud", ""), ("is a", "a"),
        ("a", "the"), ("cloud cloud", "Claude"), ("code is", "code it is"), ("cloud a", "a cloud"),
    ]

    /// The host plays pieces of file "h" in a random order, some of them short. The guest plays file "g" and a part of
    /// "h" again. Each file has words of 1 to 4 000 frames, or cues of 3 to 6 words. File "h" has words of two
    /// transcripts.
    private func session(cues: Bool, _ random: inout SeededGenerator) throws -> Session {
        var session = try transcriptSession()
        var cuts = [0, 200_000]
        for _ in 0..<5 { cuts.append(Int.random(in: 1..<200_000, using: &random)) }
        let pieces = Set(cuts).sorted()
        var start = Frames(0)
        for (from, to) in zip(pieces, pieces.dropFirst()).shuffled(using: &random) {
            let length = Frames(to - from)
            try session.place(
                Clip(id: ClipID("H\(from)"), file: "h", start: start, offset: Frames(from), length: length), on: "host")
            start = start + length
        }
        let again = Frames(Int.random(in: 0..<100_000, using: &random))
        try session.place(Clip(id: "G", file: "g", start: 0, offset: 0, length: 200_000), on: "guest")
        try session.place(Clip(id: "T", file: "h", start: 300_000, offset: again, length: 60_000), on: "guest")
        for (file, transcript) in [("h", 1), ("h", 2), ("g", 2)] as [(FileID, Int)] {
            var (frame, words) = (0, [(Int, Range<Frames>, String)]())
            let first = (session.transcripts[TranscriptID(transcript)]?.words ?? [:]).values.flatMap(\.all).count
            while frame < 190_000 {
                let count = cues ? Int.random(in: 3...6, using: &random) : 1
                let text = (0..<count).map { _ in Self.vocabulary.randomElement(using: &random)! }.joined(
                    separator: " ")
                let length = Int.random(in: 1...4_000, using: &random) * count
                words.append((first + words.count + 1, Frames(frame)..<Frames(frame + length), text))
                let gap = transcript == 2 && file == "h" ? 40_000 : 2_000
                frame += length + Int.random(in: 0..<gap, using: &random)
            }
            session.addWords(words, file: file, transcript: transcript)
        }
        return session
    }

    private func shown(_ session: Session) -> Set<Shown> {
        Set(session.words().map { Shown(text: $0.text, range: $0.range, clip: $0.occurrence.clip) })
    }

    @Test(arguments: [false, true]) func allPlacesEqualSingleCorrections(cues: Bool) throws {
        var random = SeededGenerator(seed: cues ? 7 : 3)
        var (corrected, staying) = (0, 0)
        for round in 0..<40 {
            let before = try session(cues: cues, &random)
            for (old, new) in Self.phrases {
                let typed = try CorrectedText(new)
                let places = before.places(of: old, to: typed)
                var single = before
                var reasons: [SessionError?] = []
                for place in places.reversed() {
                    let occurrences = place.words.map(\.occurrence)
                    let texts = try #require(single.texts(of: occurrences, on: place.track))
                    var parts = texts.flatMap { $0.split(separator: " ").map(String.init) }
                    parts.replaceSubrange(place.parts, with: place.newText.split(separator: " ").map(String.init))
                    do throws(SessionError) {
                        try single.correctWords(occurrences, to: CorrectedText(parts.joined(separator: " ")))
                        reasons.append(nil)
                    } catch {
                        reasons.append(error)
                    }
                }

                var all = before
                let result = all.correctAll(old, to: typed)

                let sameWords = shown(all) == shown(single)
                #expect(sameWords, "round \(round), \(old) to \(new)")
                #expect(result.staying.map(\.reason) == reasons.reversed().compactMap { $0 }, "round \(round), \(old)")
                #expect(result.corrected == places.count - result.staying.count)
                corrected += result.corrected
                staying += result.staying.count
            }
        }
        #expect(corrected > 1_000 && staying > 20, "\(corrected) corrected, \(staying) staying")
    }
}
