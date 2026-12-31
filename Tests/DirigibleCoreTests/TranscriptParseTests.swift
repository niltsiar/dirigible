import Foundation
import Testing

@testable import DirigibleCore

/// The JSON and WebVTT parsers (run transcript-1, criteria T1 to T3, and run transcript-json, criteria C6 to C10).
struct TranscriptParseTests {
    func parse(_ text: String) throws(TranscriptFileError) -> TranscriptFile {
        try TranscriptFile(data: Data(text.utf8))
    }

    /// T1. The E38 fixture (`scripts/eval/agent-transcript.json`): 11 segments with 95 words.
    @Test func whisperWords() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../scripts/eval/agent-transcript.json")
        let file = try TranscriptFile(data: Data(contentsOf: url))
        #expect(file.units.count == 95 && file.untimed == 0 && file.kind == .words)
        #expect(
            file.units.prefix(2) == [
                .init(start: 6.0, end: 6.42, text: "Welcome"), .init(start: 6.5, end: 6.75, text: "to"),
            ])
        #expect(file.units.last == .init(start: 80.9, end: 81.22, text: "time."))
        let leading = try parse(
            #"{"segments":[{"start":0,"end":1,"text":" Hi","words":[{"word":" Hi","start":0.1,"end":0.4}]}]}"#)
        #expect(leading.units == [.init(start: 0.1, end: 0.4, text: "Hi")], "the leading space goes")
    }

    /// T1. A segment with no words is one unit with the segment text and times; an empty words array too.
    @Test func whisperSegmentWithNoWords() throws {
        let file = try parse(
            #"{"segments":[{"start":1,"end":2,"text":" One two."},{"start":3,"end":4,"text":"Three","words":[]},"#
                + #"{"start":5,"end":6,"text":"x","words":[{"word":"Four","start":5.1,"end":5.5}]}]}"#)
        #expect(file.units.map(\.text) == ["One two.", "Three", "Four"])
        #expect(file.units.map(\.start) == [1, 3, 5.1])
        #expect(file.kind == .mixed, "two segments have no word times")
        #expect(try parse(#"{"segments":[{"start":1,"end":2,"text":"One."}]}"#).kind == .cues, "no segment has words")
    }

    /// A segment with no words and no text, or with no time, gives no unit, so it does not make the file mixed.
    @Test(
        arguments: [
            (#"{"start":3,"end":4,"text":" "}"#, .words), (#"{"start":4,"end":3,"text":"Back."}"#, .words),
            (#"{"start":3,"end":4,"text":"And tea."}"#, .mixed),
        ] as [(String, TranscriptFile.Kind)])
    func aSegmentWithNoTextIsNoCue(segment: String, kind: TranscriptFile.Kind) throws {
        let words = #"{"words":[{"word":" We","start":1,"end":2},{"word":" had","start":2,"end":3}]}"#
        #expect(try parse(#"{"segments":[\#(words),\#(segment)]}"#).kind == kind)
    }

    /// T1. The top-level words of the API win over its segments, which have no words.
    @Test func whisperTopLevelWords() throws {
        let file = try parse(
            #"{"text":"Hi there","segments":[{"start":0,"end":1,"text":"Hi there"}],"#
                + #""words":[{"word":"Hi","start":0,"end":0.4},{"word":"there","start":0.5,"end":1}]}"#)
        #expect(file.units.map(\.text) == ["Hi", "there"])
    }

    /// Whisper writes a space before each new word, so a word with no space is the rest of the word before it. One
    /// time is enough for the two parts, and the first word of a segment is never a rest. Half of the words have a space.
    @Test func whisperRestOfAWordJoinsItsWord() throws {
        let words =
            #"{"word":" 3","start":0,"end":0.2},{"word":".5","start":0.2,"end":0.6},{"word":" well","start":1,"end":1.2},"#
            + #"{"word":"-known","start":1.2,"end":1.5},{"word":" 20","start":2,"end":2.2},{"word":"%"},"#
            + #"{"word":" 1"},{"word":"st","start":2.5,"end":2.7}"#
        let expected: [TranscriptFile.Unit] = [
            .init(start: 0, end: 0.6, text: "3.5"), .init(start: 1, end: 1.5, text: "well-known"),
            .init(start: 2, end: 2.2, text: "20%"), .init(start: 2.5, end: 2.7, text: "1st"),
        ]
        let segments = try parse(
            #"{"segments":[{"words":[\#(words)]},{"words":[{"word":"So","start":3,"end":4},{"word":" we","start":4,"end":5}]}]}"#
        )
        #expect(
            segments.units == expected + [.init(start: 3, end: 4, text: "So"), .init(start: 4, end: 5, text: "we")]
                && segments.untimed == 0)
        #expect(try parse(#"{"words":[\#(words)]}"#).units == expected)
    }

    /// Words with no space before most of them are whole words, and so is each unit of a script that writes no
    /// spaces, also in a file with spaces.
    @Test(arguments: [
        ["In", "2024", "we", "met"], ["今日", "は", "晴れ", "。"], [" In", "2024", "we"],
        [" We", " say", " 今日", "は", " here"],
    ]) func whisperWholeWordsStayApart(words: [String]) throws {
        let items = words.enumerated().map { "{\"word\":\"\($1)\",\"start\":\($0),\"end\":\($0 + 1)}" }
        let file = try parse("{\"segments\":[{\"words\":[\(items.joined(separator: ","))]}]}")
        #expect(file.units.map(\.text) == words.map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// T1. WhisperX leaves an unaligned word (a numeral) with no start and end: it is dropped and
    /// counted, and the other words stay.
    @Test func whisperXWordWithNoTimeIsSkipped() throws {
        let file = try parse(
            #"{"segments":[{"start":0,"end":2,"text":"In 2024 we","words":[{"word":"In","start":0,"end":0.3,"score":0.9},"#
                + #"{"word":"2024"},{"word":"we","start":1.2,"end":1.5,"score":0.8}]}]}"#)
        #expect(file.units.map(\.text) == ["In", "we"])
        #expect(file.untimed == 1)
    }

    /// T1 and T3. End before start, a negative start, and a cue line that does not parse are units
    /// with no time, in JSON and in WebVTT. Control: an end equal to the start is a usable time.
    @Test func badTimeIsSkipped() throws {
        let json = try parse(
            #"{"words":[{"word":"a","start":2,"end":1},{"word":"b","start":-1,"end":1},"#
                + #"{"word":"c","start":3,"end":3},{"word":"d","start":4,"end":5}]}"#)
        #expect(json.units.map(\.text) == ["c", "d"] && json.untimed == 2, "a word with no length keeps its text")
        let vtt = try parse(
            "WEBVTT\n\n00:01.000 --> 00:00.500\nback\n\n00:0x.000 --> 00:02.000\nbad\n\n00:03.000 --> 00:03.000\nnone\n\n"
                + "00:03.000 --> 00:04.000\ngood\n")
        #expect(vtt.units.map(\.text) == ["none", "good"] && vtt.untimed == 2)
    }

    /// T2. One unit per cue: the tags go, the lines join, the cue settings and the cue ID are
    /// ignored, and the entities read.
    @Test func vttCues() throws {
        let file = try parse(
            "WEBVTT - Episode 1\nKind: captions\n\n1\n00:00:01.000 --> 00:00:02.500 align:start position:10%\n"
                + "<v Host>Hi there</v>\n<i>everyone</i> &amp; you\n\n00:00:03.000 --> 00:00:04.000\n<v.loud Guest>Hello\n"
        )
        #expect(
            file.units == [
                .init(start: 1, end: 2.5, text: "Hi there everyone & you"), .init(start: 3, end: 4, text: "Hello"),
            ])
        #expect(file.kind == .cues)
    }

    /// T2. mm:ss.ttt and hh:mm:ss.ttt, CRLF lines.
    @Test func vttShortTimes() throws {
        let file = try parse("WEBVTT\r\n\r\n01:02.250 --> 01:03.000\r\nA\r\n\r\n01:00:00.000 --> 01:00:01.500\r\nB\r\n")
        #expect(file.units.map(\.start) == [62.25, 3600] && file.units.map(\.end) == [63, 3601.5])
    }

    /// T2. NOTE, STYLE, and REGION blocks give no unit.
    @Test func vttSkipsNoteStyleRegion() throws {
        let file = try parse(
            "WEBVTT\n\nNOTE a --> b in a note\n\nSTYLE\n::cue { color: red }\n\nREGION\nid:r1\n\n"
                + "00:00.000 --> 00:01.000\nOnly\n")
        #expect(file.units.map(\.text) == ["Only"] && file.untimed == 0)
    }

    /// T3. Each refusal names its reason.
    @Test func refusals() {
        let deep = String(repeating: "[", count: 100_000)
        for text in ["not a transcript", "[1, 2]", #"{"segments": 3}"#, deep] {
            #expect(throws: TranscriptFileError.unreadable, "\(text.prefix(40))") { try parse(text) }
        }
        let onlyBadTimes = #"{"words":[{"word":"a","start":2,"end":1}]}"#
        let empty = ["{}", #"{"segments":[]}"#, "WEBVTT\n", "WEBVTT\n\n00:00.000 --> 00:01.000\n<i></i>\n"]
        for text in empty + [onlyBadTimes] {
            #expect(throws: TranscriptFileError.noTimedWord, "\(text)") { try parse(text) }
        }
        #expect(throws: TranscriptFileError.notUTF8) { try TranscriptFile(data: Data([0xFF, 0xFE, 0x00])) }
    }

    /// A Podcasting 2.0 JSON file of `segments`. A nil speaker or end is left out.
    static func podcast(_ segments: [(speaker: String?, start: Double, end: Double?, body: String)]) throws
        -> TranscriptFile
    {
        let rows = segments.map { segment -> [String: Any] in
            var row: [String: Any] = ["startTime": segment.start, "body": segment.body]
            if let speaker = segment.speaker { row["speaker"] = speaker }
            if let end = segment.end { row["endTime"] = end }
            return row
        }
        let file: [String: Any] = ["version": "1.0.0", "segments": rows]
        return try TranscriptFile(data: JSONSerialization.data(withJSONObject: file))
    }

    /// A segment of 0.5 s for each body, from second 0.
    static func podcast(_ speaker: String, _ bodies: [String], then: [(String, String)] = []) throws -> TranscriptFile {
        let all = bodies.map { (speaker, $0) } + then
        return try podcast(all.enumerated().map { ($1.0, Double($0) / 2, Double($0 + 1) / 2, $1.1) })
    }

    /// C6. The example of the Podcasting 2.0 specification.
    @Test func podcastWords() throws {
        let file = try parse(
            #"{"version": "1.0.0", "segments": ["#
                + #"{"speaker": "Darth Vader", "startTime": 0.5, "endTime": 0.75, "body": "I"},"#
                + #"{"speaker": "Darth Vader", "startTime": 1, "endTime": 1.25, "body": "am"},"#
                + #"{"speaker": "Darth Vader", "startTime": 1.5, "endTime": 2.0, "body": "your"},"#
                + #"{"speaker": "Darth Vader", "startTime": 2.25, "endTime": 2.50, "body": "father."},"#
                + #"{"speaker": "Luke", "startTime": 2.75, "endTime": 3.0, "body": "Nooooo"}]}"#)
        #expect(
            file.units == [
                .init(start: 0.5, end: 0.75, text: "I"), .init(start: 1, end: 1.25, text: "am"),
                .init(start: 1.5, end: 2, text: "your"), .init(start: 2.25, end: 2.5, text: "father."),
                .init(start: 2.75, end: 3, text: "Nooooo"),
            ])
        #expect(file.untimed == 0 && file.kind == .words && file.speakers == 2)
    }

    /// C7. A space segment gives no unit, and a punctuation segment joins its word. No word joins the word of
    /// another speaker. With no space segment, each segment is one word.
    @Test func podcastSpacesAndPunctuation() throws {
        let bodies = ["All", " ", "right", ".", " ", "So", " ", "we", " ", "go"]
        let spaced = try Self.podcast("Ana", bodies, then: [("Luis", "Because")])
        #expect(
            spaced.units == [
                .init(start: 0, end: 0.5, text: "All"), .init(start: 1, end: 2, text: "right."),
                .init(start: 2.5, end: 3, text: "So"), .init(start: 3.5, end: 4, text: "we"),
                .init(start: 4.5, end: 5, text: "go"), .init(start: 5, end: 5.5, text: "Because"),
            ])
        #expect(spaced.kind == .words)
        let bare = try Self.podcast("Ana", ["All", "right", ".", "So"])
        #expect(bare.units.map(\.text) == ["All", "right", ".", "So"])
    }

    /// C8. With a phrase in half of the segments, each segment is one cue, also with no space before it and with the
    /// times of another one. With fewer phrases, the segments are words.
    @Test func podcastPhrases() throws {
        let phrases = try Self.podcast([
            ("Ana", 1, 3, " We had one microphone."), ("Ana", 1, 3, "And two chairs."), ("Ana", 3, 4, " Yes."),
            ("Ana", 4, 5, "No."),
        ])
        #expect(
            phrases.units == [
                .init(start: 1, end: 3, text: "We had one microphone."),
                .init(start: 1, end: 3, text: "And two chairs."), .init(start: 3, end: 4, text: "Yes."),
                .init(start: 4, end: 5, text: "No."),
            ])
        #expect(phrases.kind == .cues)
        let words = try Self.podcast("Ana", ["We had one microphone.", "And", "chairs."])
        #expect(words.units.count == 3 && words.kind == .words)
    }

    /// C9. A segment with no end goes to the next later start, also with two segments at one start and with a later
    /// start before it in the file. A word takes 1.5 s of a pause at most, and a phrase takes all of it. The last one has
    /// no length. A bad time is no time.
    @Test func podcastTimes() throws {
        let file = try Self.podcast([
            ("Ana", 1, nil, "One"), ("Ana", 1, nil, "two"), ("Ana", 5, nil, "five"), ("Ana", 2, nil, "three"),
            ("Ana", -1, 0.5, "before"), ("Ana", 4, 3, "back"), ("Ana", 6, nil, "six"),
        ])
        #expect(
            file.units == [
                .init(start: 1, end: 2, text: "One"), .init(start: 1, end: 2, text: "two"),
                .init(start: 5, end: 6, text: "five"), .init(start: 2, end: 3.5, text: "three"),
                .init(start: 6, end: 6, text: "six"),
            ])
        #expect(file.untimed == 2)
        let phrases = try Self.podcast([("Ana", 1, nil, "We had one."), ("Ana", 9, nil, "And two chairs.")])
        #expect(phrases.units.first == .init(start: 1, end: 9, text: "We had one."))
    }

    /// A segment with no speaker has the speaker before it, so the rest of a word joins its word.
    @Test func podcastSpeakerOnlyAtAChange() throws {
        let file = try Self.podcast([
            ("Ana", 0, 0.5, " Right"), (nil, 0.5, 1, "."), (nil, 1, 1.5, " So"), ("Luis", 2, 2.5, " yes"),
        ])
        #expect(file.units.map(\.text) == ["Right.", "So", "yes"] && file.speakers == 2)
    }

    /// C10. The key `body` alone chooses the format. The version and other fields do not count, and a segment with no
    /// `body` is ignored. After that choice, a field of a wrong type refuses the file.
    @Test func podcastDetection() throws {
        let segments =
            #""segments":[{"startTime":1,"endTime":2,"body":"Yes.","confidence":0.9},{"startTime":2,"endTime":3},"#
            + #"{"startTime":3,"endTime":4,"body":null}]"#
        for head in [#""version":"2.0","#, "", #""version":1,"language":{"code":"en"},"#] {
            let file = try parse("{\(head)\(segments)}")
            #expect(file.units == [.init(start: 1, end: 2, text: "Yes.")] && file.untimed == 0, "\(head)")
            #expect(file.speakers == 0, "no segment has a name")
        }
        let badFields = [
            #"{"speaker":3,"startTime":1,"endTime":2,"body":"Yes."}"#, #"{"startTime":"1","endTime":2,"body":"Yes."}"#,
        ]
        for segment in badFields {
            #expect(throws: TranscriptFileError.unreadable, "\(segment)") {
                try parse(#"{"segments":[\#(segment)]}"#)
            }
        }
        let whisper = try parse(
            #"{"segments":[{"speaker":1,"start":1,"end":2,"text":" Yes.","#
                + #""words":[{"word":" Yes.","start":1,"end":2}]}]}"#)
        #expect(whisper.units == [.init(start: 1, end: 2, text: "Yes.")] && whisper.speakers == 0)
    }
}
