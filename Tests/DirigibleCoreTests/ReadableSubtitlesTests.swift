import Foundation
import Testing

@testable import DirigibleCore

/// The words of a transcript joined into subtitles and paragraphs (decision 0061, criteria C1 to C4, C7, and C13
/// of run 2026-12-29-readable-subtitles).
struct ReadableSubtitlesTests {
    typealias Unit = (start: Int, end: Int, text: String)

    /// The subtitles and the paragraphs of `units` of one transcript, which have their times in milliseconds.
    static func join(_ units: [Unit], rate: Int = 48_000) -> (subtitles: [Cue], paragraphs: [Cue]) {
        func frames(_ milliseconds: Int) -> Frames {
            Frames(Int((Double(milliseconds) / 1000 * Double(rate)).rounded()))
        }
        let list = SpeakerSubtitles(
            joining: units.map { unit in
                SpokenUnit(
                    transcript: TranscriptID(1), voice: Voice(track: nil, speaker: nil),
                    cue: Cue(start: frames(unit.start), end: frames(unit.end), text: unit.text))
            }, eachWord: false, sampleRate: rate)
        return (list.subtitles.map(\.cue), list.paragraphs.map(\.cue))
    }

    /// Each 48 kHz cue as "<start ms> <end ms> <text>".
    static func rows(_ cues: [Cue]) -> [String] {
        cues.map { "\($0.start.count / 48) \($0.end.count / 48) \($0.text)" }
    }

    /// C2. The subtitles end after a sentence, at a clause mark near the middle, and before a pause.
    @Test func aSubtitleEndsWhereAReaderExpectsIt() {
        var units: [Unit] = []
        func say(_ text: String, after pause: Int) {
            for (index, word) in text.split(separator: " ").enumerated() {
                let start = (units.last?.end ?? 0) + (index == 0 ? pause : 0)
                units.append((start, start + 300, String(word)))
            }
        }
        say("The first day was long. We had", after: 0)
        say("one microphone, two chairs, and a very old table in the kitchen of the house.", after: 200)
        say("Then it rained.", after: 700)

        #expect(
            Self.rows(Self.join(units).subtitles) == [
                "0 1500 The first day was long.",
                "1500 3500 We had one microphone, two chairs,",
                "3500 6800 and a very old table in the kitchen of the house.",
                "7500 8400 Then it rained.",
            ])
    }

    /// C2, the exact limits: a pause of 0.7 s, a sentence of 1 s, and a subtitle of 7 s.
    @Test(arguments: [44_100, 48_000]) func thePauseAndTheShortSentence(rate: Int) {
        func texts(_ units: Unit...) -> [String] { Self.join(units, rate: rate).subtitles.map(\.text) }

        #expect(texts((0, 300, "one"), (999, 1200, "two")) == ["one two"])
        #expect(texts((0, 300, "one"), (1000, 1200, "two")) == ["one", "two"])
        #expect(texts((0, 900, "Yes."), (999, 1500, "And")) == ["Yes. And"])
        #expect(texts((0, 900, "Yes."), (1000, 1500, "And")) == ["Yes.", "And"])
        #expect(texts((0, 900, "\"Yes.\""), (1000, 1500, "And")) == ["\"Yes.\"", "And"])
        #expect(texts((0, 3000, "one"), (3000, 6000, "two"), (6000, 7000, "three")) == ["one two three"])
        #expect(texts((0, 3000, "one"), (3000, 6000, "two"), (6000, 7001, "three")) == ["one two", "three"])
    }

    /// C3. A phrase keeps its place and its times, also over the next one or at one start with it. A long
    /// word stays whole, and a word with no length stays in the text.
    @Test func theUnitsThatStayWhole() {
        func rows(_ units: Unit...) -> [String] { Self.rows(Self.join(units).subtitles) }

        #expect(
            rows((0, 200, "one"), (200, 400, "I think so"), (400, 600, "two"))
                == ["0 200 one", "200 400 I think so", "400 600 two"])
        #expect(
            rows((0, 3000, "Hello there."), (2000, 5000, "How are you?"), (2000, 4000, "Not so bad."))
                == ["0 3000 Hello there.", "2000 5000 How are you?", "2000 4000 Not so bad."])
        #expect(rows((0, 1200, "Yes."), (1000, 1500, "And")) == ["0 1000 Yes.", "1000 1500 And"])
        let address = "https://example.com/notes/of/the/first/day"
        #expect(
            rows((0, 300, "see"), (300, 600, address), (600, 900, "now"))
                == ["0 300 see", "300 600 \(address)", "600 900 now"])
        #expect(ReadableSubtitles.lines(of: "see \(address) now", width: 32) == ["see", address, "now"])
        #expect(rows((0, 200, "one"), (250, 250, "two"), (300, 500, "three")) == ["0 500 one two three"])
        #expect(Self.join([]).subtitles.isEmpty)
    }

    /// A text with no word times gets two lines of the smallest width that holds it.
    @Test func aLongCueHasTwoLines() {
        func lines(_ text: String, _ width: Int = 32) -> [String] { ReadableSubtitles.twoLines(of: text, width: width) }

        let long = "We walked to the river in the morning, and we came back with two bags of wet recordings."
        #expect(
            lines(long) == [
                "We walked to the river in the morning, and we", "came back with two bags of wet recordings.",
            ])
        #expect(
            lines(long, 65) == [
                "We walked to the river in the morning, and we came back with two", "bags of wet recordings.",
            ])
        let address = "https://example.com/notes/of/the/first/day"
        #expect(lines("see \(address) now") == ["see \(address)", "now"] && lines(address) == [address])
        #expect(
            [64, 65, 90].map { lines(String(repeating: "あ", count: $0)).map(\.count) } == [
                [32, 32], [33, 32], [45, 45],
            ])
    }

    /// C13. No space is added between two characters of an unspaced script, its marks end a sentence, and a long run
    /// breaks at 32 characters, but not inside a word of another script.
    @Test func aLanguageWithNoSpaces() {
        #expect(
            Self.rows(Self.join([(0, 600, "今日は"), (600, 1200, "晴れ。"), (1200, 1800, "散歩")]).subtitles)
                == ["0 1200 今日は晴れ。", "1200 1800 散歩"])
        #expect(
            Self.join([(0, 300, "これは"), (300, 600, "Swift"), (600, 900, "です")]).subtitles.map(\.text) == [
                "これは Swift です"
            ])
        let run = String(repeating: "あ", count: 30)
        #expect(ReadableSubtitles.lines(of: run + run + "いいいいいいいいいい", width: 32).map(\.count) == [32, 32, 6])
        #expect(ReadableSubtitles.lines(of: run + "Swift" + run, width: 32) == [run, "Swift" + run.dropLast(3), "あああ"])
    }

    /// A dash starts the words of a speaker, so it stays with the word after it.
    @Test func aMarkStaysOnTheLineOfItsWord() {
        func lines(_ text: String) -> [String] { ReadableSubtitles.lines(of: text, width: 32) }

        #expect(lines("Est-ce que tu vas bien ou est-ce ?") == ["Est-ce que tu vas bien ou", "est-ce ?"])
        let run = String(repeating: "あ", count: 31)
        #expect(lines("\(run)あ ?") == [run, "あ ?"])
        #expect(lines("Did you see the game last night? - Yes") == ["Did you see the game last night?", "- Yes"])
    }

    /// A text with one unit for each character has no spaces, so a subtitle holds 64 characters. A longer text is
    /// cut at its middle.
    @Test func aUnitForEachCharacterFillsTheTwoLines() {
        func sizes(_ texts: [String]) -> [Int] {
            Self.join(texts.enumerated().map { ($0 * 50, $0 * 50 + 50, $1) }).subtitles.map(\.text.count)
        }
        #expect(sizes(Array(repeating: "あ", count: 64)) == [64])
        #expect(sizes(Array(repeating: "あ", count: 66)) == [33, 33])
        #expect(sizes(Array(repeating: "あ", count: 34) + Array(repeating: "ああああ", count: 9)) == [34, 36])
        #expect(sizes(Array(repeating: "a", count: 20) + Array(repeating: "microbus", count: 4)) == [37, 37])
    }

    /// C7. A paragraph starts after 1.5 s, after a sentence at 600 characters, and after any subtitle at 1,200.
    @Test func theParagraphs() {
        /// The count of paragraphs of a cue with `size` characters that ends in `end`, and a cue `pause` after it.
        func count(_ size: Int, _ end: String, pause: Int = 0) -> Int {
            let text = String(String(repeating: "word ", count: size).prefix(size - 2)) + "d" + end
            return Self.join([(0, 1000, text), (1000 + pause, 3000 + pause, "Next one.")]).paragraphs.count
        }

        #expect(count(20, ".", pause: 1499) == 1 && count(20, ".", pause: 1500) == 2)
        #expect(count(599, ".") == 1 && count(600, ".") == 2)
        #expect(count(600, "d") == 1 && count(1199, "d") == 1 && count(1200, "d") == 2)
        #expect(
            Self.rows(Self.join([(0, 1000, "Yes."), (1100, 1100, "It"), (1200, 1500, "rained.")]).paragraphs)
                == ["0 1500 Yes. It rained."])
    }

    /// C4. The cut takes the end of "two", all of "three", and most of "four". When it closes the gap, one subtitle
    /// goes over the join. When it leaves the hole, no subtitle spans it.
    @Test func aCutLeavesNoWordAndNoHole() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 480_000), on: "host")
        let words = ["one", "two", "three", "four", "five", "six"].enumerated().map { index, word in
            (index + 1, Frames(index * 19_200)..<Frames((index + 1) * 19_200), word)
        }
        session.addWords(words, file: "h")
        var lifted = session
        try session.rippleDelete(30_000..<72_000, on: ["host"], naming: ["host"])
        try lifted.clear(30_000..<72_000, on: ["host"])

        func rows(_ session: Session) throws -> [String] {
            let units = try session.units(ofTranscript: 1)
            return Self.rows(
                SpeakerSubtitles(joining: units, eachWord: false, sampleRate: 48_000).subtitles.map(\.cue))
        }
        #expect(try rows(session) == ["0 1525 one two five six"])
        #expect(try rows(lifted) == ["0 625 one two", "1600 2400 five six"])
    }

    /// C1. Seeded lists with equal starts, overlaps, units of no length, long words, and phrases.
    @Test(arguments: [44_100, 48_000]) func eachUnitStaysOnceWithinTheLimits(rate: Int) {
        for seed in UInt64(0)..<500 {
            var random = SplitMix(seed: seed)
            var start = 0
            let units: [Unit] = (0..<Int.random(in: 1...60, using: &random)).map { _ in
                start += [0, 0, 1, 40, 200, 700, 9000].randomElement(using: &random)!
                let length = [0, 1, 200, 900, 8000].randomElement(using: &random)!
                let size = [1, 3, 8, 9, 12, 31, 32, 33, 70].randomElement(using: &random)!
                let letter = ["x", "x", "x", "あ"].randomElement(using: &random)!
                let tail = ["", "", "", ",", ".", ".\"", " y"].randomElement(using: &random)!
                return (start, start + length, String(repeating: letter, count: size) + tail)
            }
            let fault = Self.fault(of: Self.join(units, rate: rate).subtitles, from: units, rate: rate)
            #expect(fault == nil, "seed \(seed)")
        }
    }

    /// The first broken rule of `cues`, or nil. Each unit has a text, so the characters give the units of each cue.
    static func fault(of cues: [Cue], from units: [Unit], rate: Int) -> String? {
        func frames(_ milliseconds: Int) -> Int { Int((Double(milliseconds) / 1000 * Double(rate)).rounded()) }
        func letters(_ text: String) -> String { text.replacing(" ", with: "") }
        func isPhrase(_ unit: Unit) -> Bool { unit.text.contains(" ") || unit.text.count { $0 == "あ" } > 8 }
        func inOneMillisecond(_ a: Unit, _ b: Unit) -> Bool { (frames(b.start) - frames(a.start)) * 1000 < rate }
        let phrases = units.count { isPhrase($0) }
        func isSized(_ unit: Unit) -> Bool { 2 * phrases >= units.count || isPhrase(unit) }
        var rest = units[...]
        var last: Unit?
        for (index, cue) in cues.enumerated() {
            var (own, text): ([Unit], String) = ([], "")
            while text.count < letters(cue.text).count, let unit = rest.popFirst() {
                own.append(unit)
                text += letters(unit.text)
            }
            guard text == letters(cue.text), let first = own.first else { return "a unit is lost, doubled, or moved" }
            let shown = ReadableSubtitles.twoLines(of: cue.text, width: 32)
            guard shown.count <= 2, shown.map(letters).joined() == text else { return "the two lines" }
            guard cue.start.count == frames(first.start) else { return "the start" }
            if let last, !isSized(last), !isSized(first), inOneMillisecond(last, first) {
                return "two words of one start are apart"
            }
            last = own.last
            let end = frames(own.map(\.end).max()!)
            let later = cues[index...].first { $0.start > cue.start }?.start.count
            if isSized(first) {
                guard own.count == 1, cue.text == first.text, cue.end.count == end else { return "an authored unit" }
                continue
            }
            guard cue.end.count == min(end, later ?? end) else { return "the end of a cue of words" }
            guard cue.end > cue.start || end == cue.start.count else { return "a cue with no length" }
            if own.count == 1 || zip(own, own.dropFirst()).contains(where: { inOneMillisecond($0, $1) }) { continue }
            let lines = ReadableSubtitles.lines(of: cue.text, width: 32)
            guard lines.count <= 2, lines.allSatisfy({ $0.count <= 32 }), lines.map(letters).joined() == text else {
                return "the lines"
            }
            guard ReadableSubtitles.lines(of: cue.text, width: 65).count == 1 else { return "the WebVTT line" }
            guard end - cue.start.count <= 7 * rate else { return "the time" }
        }
        return rest.isEmpty ? nil : "a unit is lost"
    }
}
