import DirigibleCore
import Foundation
import TestSupport
import Testing

@testable import DirigibleTimeline

/// The order of the lines when people speak at once.
extension TranscriptTextTests {
    /// One person of a random talk of 2 min with no pause of 1.5 s.
    private enum Talker: CaseIterable {
        /// Sentences of 1 to 12 words with an end mark.
        case marked
        /// The same with no marks.
        case unmarked
        /// One word of 0.3 s each 1 to 1.5 s, with no mark.
        case short

        /// The longest sentence: 12 words, or the 31 words of 9 letters that have 300 characters. One word and the
        /// pause after it have 1.6 s or less.
        var longestSentence: Frames { Frames((self == .marked ? 12 : 31) * 76_800) }

        func words(_ random: inout SeededGenerator) -> [Spoken] {
            var words: [Spoken] = []
            var start = Int.random(in: 0..<96_000, using: &random)
            func say(_ text: String, _ length: Int, pause: Int) {
                words.append((start, start + length, text))
                start += length + pause
            }
            while start < 5_760_000 {
                guard self != .short else {
                    say("yeah", 14_400, pause: Int.random(in: 33_600...57_600, using: &random))
                    continue
                }
                let count = Int.random(in: 1...12, using: &random)
                for index in 1...count {
                    let pauses = index == count ? [0, 9_600, 24_000, 48_000] : [0, 0, 0, 4_800, 38_400]
                    let pause = pauses.randomElement(using: &random) ?? 0
                    let text = index == count && self == .marked ? "abcdefgh." : "abcdefghi"
                    say(text, Int.random(in: 4_800...28_800, using: &random), pause: pause)
                }
            }
            return words
        }
    }

    /// Runs `check` on 60 random sessions of two or three people, with the longest sentence of each track.
    private static func eachTalk(_ check: (Int, Session, TranscriptText, [TrackID: Frames]) throws -> Void) throws {
        for seed in 0..<60 {
            var random = SeededGenerator(seed: UInt64(seed))
            let talkers = Talker.allCases.shuffled(using: &random).prefix(2 + seed % 2)
            var voices: [Voice] = []
            var longest: [TrackID: Frames] = [:]
            for (index, talker) in talkers.enumerated() {
                voices.append(try Voice("t\(index)", "Speaker \(index)", talker.words(&random)))
                longest[TrackID("t\(index)")] = talker.longestSentence
            }
            let session = try Self.session(voices)
            try check(seed, session, TranscriptText(session: session), longest)
        }
    }

    @Test func eachLineStandsAtItsTime() throws {
        try Self.eachTalk { seed, session, text, _ in
            let words = session.words().map(\.occurrence)
            #expect(
                text.units.count == words.count && Set(text.units.map(\.occurrence)) == Set(words),
                "seed \(seed): a word is missing or is there two times")
            let starts = text.units.indices.filter { $0 == 0 || text.lines[$0] != text.lines[$0 - 1] }
                .map { text.units[$0].frames.lowerBound }
            #expect(starts == starts.sorted(), "seed \(seed): a line starts before the line above it")
        }
    }

    /// A selection of two words at the border of two lines has the time from the start of the second to the end of the
    /// first, so a step back over more than one sentence cuts audio that the two words do not show.
    @Test func aStepToTheNextLineGoesBackByOneSentenceAtMost() throws {
        try Self.eachTalk { seed, _, text, longest in
            let far = zip(text.units.indices, text.units.indices.dropFirst()).first { above, below in
                let back = text.units[above].frames.upperBound - text.units[below].frames.lowerBound
                return text.lines[above] != text.lines[below] && back > longest[text.units[above].track, default: .zero]
            }?.0
            #expect(far == nil, "seed \(seed): the next line starts too early")
        }
    }

    @Test func aPauseWithAnotherVoiceEndsALine() throws {
        try Self.eachTalk { seed, session, text, _ in
            let words = session.words().enumerated().map { ($0.element.occurrence, $0.offset) }
            let places = Dictionary(uniqueKeysWithValues: words)
            let joined = zip(text.units.indices, text.units.indices.dropFirst()).first { left, right in
                let pause = text.units[right].frames.lowerBound - text.units[left].frames.upperBound
                return text.lines[left] == text.lines[right] && pause >= 33_600
                    && places[text.units[right].occurrence] != places[text.units[left].occurrence].map { $0 + 1 }
            }?.0
            #expect(joined == nil, "seed \(seed): a line goes on over a pause with another voice")
        }

        // 150 replies with no mark, one each 1.4 s, over one speech.
        let yeah = (0..<150).map { (14_400 + $0 * 67_200, 28_800 + $0 * 67_200, "yeah") }
        let text = TranscriptText(
            session: try Self.session([
                Voice("host", "Host", Self.speech(440, sentence: 10)), Voice("guest", "Guest", yeah),
            ]))
        #expect(text.backchannels.count == 150)
        #expect(text.headers.allSatisfy { Self.slice(text, $0.range).hasPrefix("Host") })
    }

    /// The words of `text`, one each `step` frames from `start`.
    private static func say(_ text: String, from start: Int = 0, step: Int = 12_000) -> [Spoken] {
        text.split(separator: " ").enumerated().map { index, word in
            (start + index * step, start + index * step + step * 9 / 10, String(word))
        }
    }

    @Test func twoPeopleAtOnceKeepTheirSentencesWhole() throws {
        let today = "Today we talk about the harbour and the people who work there every day."
        let text = TranscriptText(
            session: try Self.session([
                Voice("host", "Host", Self.say("Welcome to the show. " + today)),
                Voice("guest", "Guest", Self.say("Thank you for the invitation.", from: 4_800)),
            ]))
        #expect(
            text.string == """
                Host · 0:00:00
                Welcome to the show.
                Guest · 0:00:00
                Thank you for the invitation.
                Host · 0:00:01
                \(today)

                """)
    }

    /// The replies are less than 1.5 s apart, so they are one turn of more than 1 s.
    @Test func repliesCloseTogetherAreReplyLines() throws {
        let host = "We built the harbour in two years. It was hard. Then the ships came in. We had work for all."
        let replies = [(43_200, 57_600, "Mm-hm."), (124_800, 139_200, "Yeah."), (187_200, 201_600, "Right.")]
        let text = TranscriptText(
            session: try Self.session([Voice("host", "Host", Self.say(host)), Voice("guest", "Guest", replies)]))
        #expect(
            text.string == """
                Host · 0:00:00
                We built the harbour in two years.
                Guest · 0:00:00: Mm-hm.
                It was hard. Then the ships came in.
                Guest · 0:00:02: Yeah.
                We had work for all.
                Guest · 0:00:03: Right.

                """)
    }

    /// The host stops for 1.3 s with no mark. A turn of 1.2 s in that pause splits the speech. A turn of 0.9 s does not,
    /// and two turns of 0.5 s by two people do not.
    @Test func aClearTurnSplitsASpeechWithNoMarks() throws {
        let host = [(0, 24_000, "do"), (24_000, 48_000, "you"), (110_400, 134_400, "great")]
        func text(_ others: Voice...) throws -> String {
            TranscriptText(session: try Self.session([Voice("host", "Host", host)] + others)).string
        }

        #expect(
            try text(Voice("guest", "Guest", [(50_400, 79_200, "yes"), (79_200, 108_000, "sure")]))
                == "Host · 0:00:00\ndo you\nGuest · 0:00:01\nyes sure\nHost · 0:00:02\ngreat\n")
        #expect(
            try text(Voice("guest", "Guest", [(50_400, 72_000, "yes"), (72_000, 93_600, "sure")]))
                == "Host · 0:00:00\ndo you\nGuest · 0:00:01: yes sure\ngreat\n")
        #expect(
            try text(
                Voice("guest", "Guest", [(50_400, 74_400, "yes")]),
                Voice("third", "Third", [(79_200, 103_200, "sure")]))
                == "Host · 0:00:00\ndo you\nGuest · 0:00:01: yes\nThird · 0:00:01: sure\ngreat\n")
    }
}
