import Foundation
import Testing

@testable import DirigibleAudio

/// Times are in ticks of 10 ms, the frame of the word end step and the time unit of whisper.cpp.
struct WordEndsTests {
    /// Samples at -6 dBFS in each burst and digital silence elsewhere, at 16 kHz. The step reads
    /// only the peak of each frame, so a flat burst does for a tone.
    static func samples(_ bursts: [Range<Int>], ticks: Int) -> [Float] {
        var out = [Float](repeating: 0, count: ticks * 160)
        for burst in bursts {
            let range = (burst.lowerBound * 160)..<min(burst.upperBound * 160, out.count)
            out.replaceSubrange(range, with: repeatElement(0.5, count: range.count))
        }
        return out
    }

    static func word(_ text: String, _ start: Int, _ end: Int) -> TimedWord {
        TimedWord(text: text, start: start, end: end)
    }

    /// Checks the contract of the step on one input: each word has start < end, and ends at or
    /// before the start of the next word. A word that took the empty-interval clause ends at most
    /// at the next start, the piece end, and its start + 1 s, or one tick after its start when that
    /// cap is not after it. Any other word ends at its token end, at the start of a gap within 1 s
    /// of its token end, or at the next start.
    static func checkContract(_ words: [TimedWord], samples: [Float], _ comment: Comment) {
        let placed = WordEnds.place(words, samples: samples, language: "en")
        let levels = WordEnds.levels(of: samples)
        let gaps = WordEnds.gaps(in: levels, floor: WordEnds.floor(of: levels))
        #expect(placed.count == words.count, comment)
        for (k, (word, out)) in zip(words, placed).enumerated() {
            let next = k + 1 < placed.count ? placed[k + 1].start : Int.max
            #expect(out.start < out.end, "\(comment): word \(k) \(word) gives \(out)")
            #expect(out.end <= next, "\(comment): word \(k) \(word) gives \(out), next start \(next)")
            let gapEnd = gaps.contains { $0.lowerBound == out.end && WordEnds.distance(word.end, $0) <= 100 }
            let cap = min(next, levels.count, out.start + 100)
            let clauseEnd = cap > out.start ? out.end <= cap : out.end == out.start + 1
            #expect(
                out.end == word.end || gapEnd || clauseEnd || out.end == next,
                "\(comment): word \(k) \(word) gives \(out)")
        }
    }

    @Test func everyWordEndsAfterItStarts() {
        // The cascade: "7," takes the gap 213..<242 and reverts, so the gap goes back; "carry" has a
        // token start after that gap end, takes the gap 246..<270, and reverts too.
        let cascade = Self.samples([150..<213, 242..<246, 270..<330], ticks: 400)
        let cascadeWords = [
            Self.word("at", 150, 200), Self.word("7,", 245, 250), Self.word("carry", 250, 252),
            Self.word("on", 255, 330),
        ]
        Self.checkContract(cascadeWords, samples: cascade, "cascade")
        #expect(
            WordEnds.place(cascadeWords, samples: cascade, language: "en") == [
                Self.word("at", 150, 200), Self.word("7,", 245, 250), Self.word("carry", 250, 252),
                Self.word("on", 255, 330),
            ])

        var random = SeededGenerator(seed: 24)
        for trial in 0..<80 {
            var bursts: [Range<Int>] = []
            var words: [TimedWord] = []
            var tick = Int.random(in: 0...80, using: &random)
            let pauses = trial % 5 != 0
            while tick < 800 {
                let length = Int.random(in: 10...90, using: &random)
                bursts.append(tick..<(tick + length))
                let jitter = { (spread: Int) in Int.random(in: -spread...spread, using: &random) }
                let start = max(0, tick + jitter(40))
                let end: Int
                switch Int.random(in: 0..<10, using: &random) {
                case 0: end = start
                case 1: end = max(0, start - Int.random(in: 1...20, using: &random))
                default: end = max(0, tick + length + jitter(60))
                }
                let mark = [",", ".", "", "", ""].randomElement(using: &random)!
                words.append(Self.word("w\(words.count)\(mark)", start, end))
                tick += length + (pauses ? Int.random(in: 0...70, using: &random) : 0)
            }
            Self.checkContract(words, samples: Self.samples(bursts, ticks: tick + 20), "trial \(trial)")
        }
    }

    @Test func aLateTokenStartMovesToThePreviousGapEnd() {
        let samples = Self.samples([100..<150, 200..<260], ticks: 320)
        let placed = WordEnds.place(
            [Self.word("one", 100, 150), Self.word("two", 230, 260)], samples: samples, language: "en")
        #expect(placed[1].start == 200)
    }

    @Test func aLastWordWithAnEmptyIntervalEndsAtTheFirstQuietFrame() {
        let quiet = WordEnds.place(
            [Self.word("end", 100, 100)], samples: Self.samples([100..<160], ticks: 300), language: "en")
        #expect(quiet == [Self.word("end", 100, 160)])
        let runOn = WordEnds.place(
            [Self.word("end", 100, 100)], samples: Self.samples([100..<160], ticks: 160), language: "en")
        #expect(runOn == [Self.word("end", 100, 160)])
    }

    /// The pause starts 0.35 s after the token end: a word that ends in punctuation takes it, and another word does not.
    @Test func aMarkWithASpaceMovesNoTime() {
        let samples = Self.samples([0..<180, 240..<300], ticks: 400)
        func times(_ text: String) -> [Range<Int>] {
            WordEnds.place(
                [Self.word(text, 100, 145), Self.word("Voici", 245, 290)], samples: samples, language: "fr"
            ).map { $0.start..<$0.end }
        }
        for text in ["fait", "fait ?"] { #expect(times(text) == [100..<145, 245..<300], "\(text)") }
        for text in ["fait?", "etc.", "etc. ?", "etc. ? !", "10%,", "10%, ?"] {
            #expect(times(text) == [100..<180, 240..<300], "\(text)")
        }
    }

    /// "one" ends at 95, and "two" starts at the last burst or at the end of the word.
    static let longWords: [(name: String, text: String, bursts: [Range<Int>], word: Range<Int>, voice: Range<Int>)] = [
        ("the end is nearer", "long", [60..<130, 400..<480], 100..<450, 400..<450),
        ("the start is nearer", "long", [60..<130, 400..<450, 700..<750], 100..<450, 100..<130),
        ("1.05 s from the end", "long", [60..<130, 400..<450, 555..<600], 100..<450, 400..<450),
        ("1.06 s from the end", "long", [60..<130, 400..<450, 556..<600], 100..<450, 100..<130),
        ("a pause of 0.69 s", "long", [60..<130, 199..<290], 100..<250, 100..<250),
        ("a pause of 0.70 s", "long", [60..<130, 200..<290], 100..<250, 200..<250),
        ("over 1.0 s of voice after the pause", "long", [60..<130, 200..<480], 100..<440, 340..<440),
        ("4.00 s with no pause", "long", [60..<600], 100..<500, 100..<500),
        ("voice at the start only", "long", [60..<130, 235..<240, 300..<350], 100..<240, 100..<130),
        ("voice at the end only, 2.50 s", "long", [60..<130, 345..<385, 640..<700], 135..<385, 345..<385),
        ("voice at the end only, 2.51 s", "long", [60..<130, 345..<386, 640..<700], 135..<386, 135..<145),
        ("0.10 s of voice at the start", "long", [60..<130, 300..<309, 340..<400], 120..<309, 120..<130),
        ("two pauses, the end is nearer", "long", [60..<130, 220..<260, 350..<480], 100..<380, 350..<380),
        ("two pauses, the start is nearer", "long", [60..<130, 220..<260, 350..<380, 700..<750], 100..<380, 100..<130),
        ("a number, half of it pause", "612", [60..<130, 230..<310], 100..<300, 100..<300),
        ("a number, over half of it pause", "612", [60..<130, 231..<310], 100..<300, 231..<300),
    ]

    @Test(arguments: Self.longWords)
    func aWordOverAPauseKeepsTheVoiceAtOneEdge(
        name: String, text: String, bursts: [Range<Int>], word: Range<Int>, voice: Range<Int>
    ) {
        let last = bursts[bursts.count - 1]
        let two = max(last.lowerBound, word.upperBound)
        let words = [
            Self.word("one", 60, 95), Self.word(text, word.lowerBound, word.upperBound),
            Self.word("two", two, last.upperBound),
        ]
        let placed = WordEnds.place(words, samples: Self.samples(bursts, ticks: 800), language: "en")
        #expect(placed[1] == Self.word(text, voice.lowerBound, voice.upperBound), "\(name)")
        #expect([placed[0], placed[2]] == [words[0], words[2]], "\(name)")
    }

    /// The silence at the start of a piece is a pause. The last word has no neighbour after it.
    @Test func theFirstAndTheLastWordOfAPieceKeepTheirVoice() {
        let first = WordEnds.place(
            [Self.word("long", 0, 450), Self.word("two", 700, 750)],
            samples: Self.samples([400..<450, 700..<750], ticks: 800), language: "en")
        #expect(first[0] == Self.word("long", 400, 450), "the first word starts in the silence")
        let voiced = WordEnds.place(
            [Self.word("long", 100, 450), Self.word("two", 700, 750)],
            samples: Self.samples([100..<130, 400..<450, 700..<750], ticks: 800), language: "en")
        #expect(voiced[0] == Self.word("long", 100, 130), "the first word starts with voice")
        for (start, voice) in [(195, 195..<230), (196, 400..<450)] {
            let last = WordEnds.place(
                [Self.word("one", 60, 95), Self.word("long", start, 450)],
                samples: Self.samples([60..<230, 400..<450], ticks: 800), language: "en")
            #expect(last[1] == Self.word("long", voice.lowerBound, voice.upperBound), "start \(start)")
        }
    }

    @Test(arguments: ThinSegments.unspacedLanguages.sorted())
    func aPhraseOfALanguageWithNoSpacesKeepsItsTime(language: String) {
        let phrase = [Self.word("phrase", 100, 450)]
        let samples = Self.samples([60..<130, 400..<450], ticks: 800)
        #expect(WordEnds.place(phrase, samples: samples, language: language) == phrase)
    }

    /// Silence, sound at one level, and voice with pauses of up to 30 s, under words of up to 40 s. Every other word
    /// is a number.
    @Test func aWordWithALongPauseKeepsAtMostOneSecondAtOneEdge() {
        var random = SeededGenerator(seed: 65)
        for trial in 0..<120 {
            let ticks = 6000
            var bursts: [Range<Int>] = []
            var tick = 0
            while trial % 6 != 0, tick < ticks {
                let length = Int.random(in: 1...400, using: &random)
                bursts.append(tick..<(tick + length))
                tick += length + (trial % 6 == 1 ? 0 : Int.random(in: 1...3000, using: &random))
            }
            var words: [TimedWord] = []
            var start = 0
            while start < ticks {
                let end = start + Int.random(in: 0...4000, using: &random)
                words.append(Self.word(words.count.isMultiple(of: 2) ? "word" : "612", start, end))
                start = end + Int.random(in: 0...300, using: &random)
            }
            let samples = Self.samples(bursts, ticks: ticks)
            Self.checkContract(words, samples: samples, "trial \(trial)")

            let levels = WordEnds.levels(of: samples)
            let floor = WordEnds.floor(of: levels)
            let quiet = levels.map { $0 <= floor }
            let whole = WordEnds.place(words, samples: samples, language: "ja")
            for (before, after) in zip(whole, WordEnds.place(words, samples: samples, language: "en")) {
                let range = (before.start..<before.end).clamped(to: quiet.indices)
                let pauses = quiet[range].split(whereSeparator: { !$0 }).map(\.count).filter { $0 >= 70 }
                let voiced = before.text == "612" && pauses.reduce(0, +) * 2 <= before.end - before.start
                if pauses.isEmpty || voiced {
                    #expect(after == before, "trial \(trial)")
                } else {
                    #expect(after.end - after.start <= 100, "trial \(trial): \(before) gives \(after)")
                    #expect(after.start == before.start || after.end == before.end, "trial \(trial)")
                }
            }
        }
    }

    @Test func eachGapGoesToOneWordInTimeOrder() {
        var random = SeededGenerator(seed: 7)
        for _ in 0..<50 {
            var gaps: [Range<Int>] = []
            var tick = 0
            for _ in 0..<20 {
                tick += Int.random(in: 5...60, using: &random)
                let length = Int.random(in: 20...80, using: &random)
                gaps.append(tick..<(tick + length))
                tick += length
            }
            var words: [TimedWord] = []
            var at = 0
            while at < tick {
                let end = at + Int.random(in: 5...50, using: &random)
                words.append(Self.word(Bool.random(using: &random) ? "w," : "w", at, end))
                at = end + Int.random(in: 0...30, using: &random)
            }
            let taken = WordEnds.alignment(of: words, to: gaps).compactMap { $0 }
            #expect(taken == taken.sorted() && Set(taken).count == taken.count)
        }
    }
}
