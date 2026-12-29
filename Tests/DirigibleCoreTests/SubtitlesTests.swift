import Foundation
import Testing

@testable import DirigibleCore

/// The file text of a transcript (decision 0061, criterion C11 of run 2026-10-22-take-sync).
struct SubtitlesTests {
    /// The file of `text`, imported on a track with one clip of 20 s.
    func file(_ text: String, as form: TranscriptForm = .subtitles(.srt, eachWord: false)) throws -> String {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 1_000_000), on: "host")
        try session.importTranscript(TranscriptFile(data: Data(text.utf8)), name: "t", track: "host", at: 0)
        return try session.transcriptFile(ofTranscript: 1, as: form).text
    }

    /// The Whisper JSON of `segments`: words of 300 ms, or one text of 300 ms with no word times.
    func whisper(_ segments: [(text: String?, words: [String])]) -> String {
        var clock = 0.0
        func item(_ key: String, _ text: String) -> String {
            defer { clock += 0.3 }
            return "\"\(key)\":\"\(text)\",\"start\":\(clock),\"end\":\(clock + 0.3)"
        }
        let items = segments.map { segment in
            segment.text.map { "{\(item("text", $0))}" }
                ?? "{\"words\":[\(segment.words.map { "{\(item("word", $0))}" }.joined(separator: ","))]}"
        }
        return "{\"segments\":[\(items.joined(separator: ","))]}"
    }

    /// Each cue of a subtitle file stays one subtitle, in a script with no spaces and with short cues too: half of
    /// the cues of a file with "Yes." and "No." are phrases.
    @Test(arguments: [
        ["大家好欢迎收听今天的节目", "我们今天来聊一聊播客录音", "先从话筒开始说起好不好"],
        ["今日は新しいマイクの話をします。", "はい。", "まず机の上を片付けてください。"],
        ["How was the trip?", "Yes.", "No.", "We came back early."], ["Part 1", "Part 2", "Part 3"],
    ]) func eachCueOfASubtitleFileStaysWhole(texts: [String]) throws {
        // Two cues start within 1 s, so a sentence mark alone keeps none apart.
        let srt = texts.enumerated().map { "\($0 + 1)\n00:00:00,\($0 + 1)00 --> 00:00:00,\($0 + 2)00\n\($1)\n" }
            .joined(separator: "\n")
        #expect(try file(srt) == srt)
    }

    /// A Whisper segment with no word times stays alone among the words of the other segments.
    @Test func aSegmentWithNoWordTimesStaysAlone() throws {
        let json = whisper([
            (nil, [" We", " had", " tea"]), (" and then it", []), (nil, [" rained", " all", " day."]),
        ])
        #expect(
            try file(json, as: .subtitles(.vtt, eachWord: false)).components(separatedBy: "\n\n").dropFirst()
                == [
                    "00:00:00.000 --> 00:00:00.900\nWe had tea", "00:00:00.900 --> 00:00:01.200\nand then it",
                    "00:00:01.200 --> 00:00:02.100\nrained all day.\n",
                ])
    }

    /// Whisper writes a dash before a word, and a sign after a number, in the unit of the word.
    @Test func aWordWithADashOrASignJoinsItsSentence() throws {
        let json = whisper([(nil, [" We", " waited", " - very", " long", " for", " 10 %", " of", " it."])])
        #expect(try file(json) == "1\n00:00:00,000 --> 00:00:02,400\nWe waited - very long for 10 %\nof it.\n")
    }

    /// A cue of 100 characters has two lines in SRT, and in WebVTT, where the width of joined words is one line.
    @Test func aLongCueHasTwoLinesInEachForm() throws {
        let text =
            "We walked to the river in the morning, and we came back with two bags of wet recordings and no shoes"
        let srt = try file("1\n00:00:00,000 --> 00:00:09,000\n\(text)\n")
        let vtt = try file("1\n00:00:00,000 --> 00:00:09,000\n\(text)\n", as: .subtitles(.vtt, eachWord: false))

        #expect(
            srt.hasSuffix(
                "\nWe walked to the river in the morning, and we came\nback with two bags of wet recordings and no shoes\n"
            ))
        #expect(
            vtt.hasSuffix(
                "\nWe walked to the river in the morning, and we came back with two\nbags of wet recordings and no shoes\n"
            ))
    }

    /// C11. A subtitle with no length is left out and counted, a word with no length stays in a subtitle
    /// of several words, and the transcript choice is checked.
    @Test func theTranscriptChoiceAndTheEmptyRange() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords([(1, 10_000..<20_000, "one"), (2, 30_000..<30_000, "none")], file: "h")
        session.addWords([(1, 50_000..<60_000, "other")], file: "h", transcript: 2)

        func file(_ transcript: Int?, eachWord: Bool = true, of session: Session) throws -> (text: String, left: Int) {
            try session.transcriptFile(ofTranscript: transcript, as: .subtitles(.srt, eachWord: eachWord))
        }

        #expect(throws: SubtitleError.severalTranscripts([1, 2])) { try file(nil, of: session) }
        #expect(throws: SubtitleError.unknownTranscript(3)) { try file(3, of: session) }
        let (words, joined) = (try file(1, of: session), try file(1, eachWord: false, of: session))
        #expect(words.text == "1\n00:00:00,208 --> 00:00:00,417\none\n" && words.left == 1)
        #expect(joined.text == "1\n00:00:00,208 --> 00:00:00,625\none none\n" && joined.left == 0)
        #expect(try file(2, of: session).text == "1\n00:00:01,042 --> 00:00:01,250\nother\n")
        session.addWords([(1, 5_000..<5_000, "z")], file: "h", transcript: 3)
        #expect(throws: SubtitleError.noCue) { try file(3, of: session) }
        #expect(throws: SubtitleError.noTranscript) { try file(nil, of: Session(sampleRate: 48_000)) }
        #expect(throws: SubtitleError.unknownTranscript(1)) { try file(1, of: Session(sampleRate: 48_000)) }
    }
}
