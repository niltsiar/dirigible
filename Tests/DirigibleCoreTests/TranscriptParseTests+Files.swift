import Foundation
import Testing

@testable import DirigibleCore

/// The WebVTT and SRT files of other programs (run release-10-hardening, criteria H1 to H4).
extension TranscriptParseTests {
    /// A file, and the start in seconds and the text of each cue that it gives. Each cue has 1 s.
    struct CueFile: CustomTestStringConvertible {
        let testDescription: String
        let text: String
        let cues: [(start: Double, text: String)]

        init(_ name: String, _ text: String, _ cues: [(start: Double, text: String)]) {
            (testDescription, self.text, self.cues) = (name, text, cues)
        }

        /// A WebVTT file with one cue of 1 s to 2 s.
        static func vtt(_ name: String, cue text: String, gives read: String) -> CueFile {
            CueFile(name, "WEBVTT\n\n00:01.000 --> 00:02.000\n\(text)\n", [(1, read)])
        }

        func check() throws {
            let file = try TranscriptFile(data: Data(text.utf8))
            let expected = cues.map { TranscriptFile.Unit(start: $0.start, end: $0.start + 1, text: $0.text) }
            #expect(file.units == expected)
            #expect(file.untimed == 0)
        }
    }

    static let headerWithNoBlankLine = """
        WEBVTT
        Kind: captions
        00:01.000 --> 00:02.000
        One

        00:03.000 --> 00:04.000
        Two
        """
    static let numberedVTT = """
        WEBVTT
        1
        00:01.000 --> 00:02.000
        One
        2
        00:03.000 --> 00:04.000
        Two
        3
        00:05.000 --> 00:06.000
        Three
        """
    static let numberedSRT = """
        1
        00:00:01,000 --> 00:00:02,000
        One
        2
        00:00:03,000 --> 00:00:04,000
        Two
        3
        00:00:05,000 --> 00:00:06,000
        Three
        """
    static let vttWithNoNumber: String = numberedVTT.replacing(/\n[123]\n/, with: "\n")

    static let otherPrograms: [CueFile] = [
        .vtt("quotes", cue: "don&#39;t &quot;go&quot;", gives: "don't \"go\""),
        .vtt("spaces and numbers", cue: "a&nbsp;b &#x2019; &#146; &apos;", gives: "a b \u{2019} \u{2019} '"),
        .vtt("a mark of direction", cue: "&lrm;a", gives: "\u{200E}a"),
        CueFile("a tab after the end", "WEBVTT\n\n00:01.000 --> 00:02.000\talign:start\nOne\n", [(1, "One")]),
        CueFile(
            "identifiers like block names",
            """
            WEBVTT

            NOTES 1
            00:01.000 --> 00:02.000
            One

            REGIONAL-2
            00:03.000 --> 00:04.000
            Two

            STYLE 2
            00:05.000 --> 00:06.000
            Three
            """, [(1, "One"), (3, "Two"), (5, "Three")]),
        CueFile(
            "no blank line after WEBVTT", "WEBVTT\n00:01.000 --> 00:02.000\nOne\n\n00:03.000 --> 00:04.000\nTwo\n",
            [(1, "One"), (3, "Two")]),
        CueFile("no blank line after the header", headerWithNoBlankLine, [(1, "One"), (3, "Two")]),
        CueFile(
            "the same with CRLF", headerWithNoBlankLine.replacing("\n", with: "\r\n"), [(1, "One"), (3, "Two")]),
        CueFile("no blank line, with numbers", numberedVTT, [(1, "One"), (3, "Two"), (5, "Three")]),
        CueFile("no blank line and no number", vttWithNoNumber, [(1, "One"), (3, "Two"), (5, "Three")]),
        CueFile(
            "no blank line and no fraction", "WEBVTT\n\n00:01 --> 00:02\nOne\n00:03 --> 00:04\nTwo\n",
            [(1, "One"), (3, "Two")]),
        CueFile(
            "an identifier with no blank line",
            "WEBVTT\n\n00:01.000 --> 00:02.000\nOne\nintro\n00:03.000 --> 00:04.000\nTwo\n",
            [(1, "One intro"), (3, "Two")]),
        CueFile(
            "the largest number in WebVTT",
            "WEBVTT\n\n\(Int.max)\n00:01.000 --> 00:02.000\nOne\n\(Int.max)\n00:03.000 --> 00:04.000\nTwo\n",
            [(1, "One \(Int.max)"), (3, "Two")]),
        CueFile("a tab in SRT", "1\n00:00:01,000 --> 00:00:02,000\tX1:10\nOne\n", [(1, "One")]),
        CueFile("SRT with no blank line", numberedSRT, [(1, "One"), (3, "Two"), (5, "Three")]),
        CueFile(
            "a year before the index",
            "1\n00:00:01,000 --> 00:00:02,000\nIn\n1999\n2\n00:00:03,000 --> 00:00:04,000\nTwo\n",
            [(1, "In 1999"), (3, "Two")]),
    ]

    /// H1 and H2.
    @Test(arguments: otherPrograms) func filesOfOtherPrograms(file: CueFile) throws { try file.check() }

    static let goodFiles: [CueFile] = [
        .vtt("a reference reads once", cue: "&amp;lt; &amp;#39;", gives: "&lt; &#39;"),
        .vtt(
            "other references", cue: "&copy; &foo; AT&T &#39 &#xD800; &#x110000; &#99999999999;",
            gives: "&copy; &foo; AT&T &#39 &#xD800; &#x110000; &#99999999999;"),
        CueFile(
            "comments",
            """
            WEBVTT

            NOTE
            Two lines
            of text

            NOTE\ta tab

            NOTE hidden
            00:05.000 --> 00:06.000
            Hidden

            00:01.000 --> 00:02.000
            One
            """, [(1, "One")]),
        CueFile(
            "a style and a region",
            """
            WEBVTT

            STYLE
            <!-- red -->
            ::cue { color: red }

            REGION\u{20}
            id:r1

            00:01.000 --> 00:02.000
            One
            """, [(1, "One")]),
        CueFile(
            "a header with an arrow",
            "WEBVTT\nKind: captions\nNote: a --> b\nLanguage: en\n\n00:01.000 --> 00:02.000\nOne\n", [(1, "One")]),
        .vtt("an arrow in a text", cue: "from\nA --> B\nto", gives: "from A --> B to"),
        .vtt("an arrow and dots in a text", cue: "from\nVersion 1.0 --> 2.0\nto", gives: "from Version 1.0 --> 2.0 to"),
        .vtt("a clock range in a text", cue: "Open\n10:00 --> 11:00\ntoday", gives: "Open 10:00 --> 11:00 today"),
        .vtt(
            "an escaped timing line", cue: "Write\n00:05.000 --&gt; 00:06.000",
            gives: "Write 00:05.000 --> 00:06.000"),
        CueFile(
            "numbers that end a text",
            "1\n00:00:01,000 --> 00:00:02,000\nIn\n2\n\n2\n00:00:03,000 --> 00:00:04,000\nFor\n3\n",
            [(1, "In 2"), (3, "For 3")]),
        CueFile(
            "a count in cues with no number",
            "00:00:01,000 --> 00:00:02,000\n1\n00:00:03,000 --> 00:00:04,000\n2\n00:00:05,000 --> 00:00:06,000\n3\n",
            [(1, "1"), (3, "2"), (5, "3")]),
        CueFile(
            "a year before a cue with no number",
            "1\n00:00:01,000 --> 00:00:02,000\nIn\n1999\n00:00:03,000 --> 00:00:04,000\nTwo\n",
            [(1, "In 1999"), (3, "Two")]),
        CueFile(
            "large numbers in SRT",
            """
            \(Int.max)
            00:00:01,000 --> 00:00:02,000
            One
            \(Int.max)
            00:00:03,000 --> 00:00:04,000
            Two
            123456789012345678901234567890
            00:00:05,000 --> 00:00:06,000
            Three
            """, [(1, "One \(Int.max)"), (3, "Two 123456789012345678901234567890"), (5, "Three")]),
        .vtt("an open mark in WebVTT", cue: "<i>a</i> < b", gives: "a < b"),
        CueFile(
            "an open mark before a style in SRT", "1\n00:00:01,000 --> 00:00:02,000\n<i>a</i> < b {\\i1}c{\\i0}\n",
            [(1, "a < b c")]),
        CueFile(
            "an open style before a tag in SRT", "1\n00:00:01,000 --> 00:00:02,000\n{\\an8}a {\\b <i>c</i>\n",
            [(1, "a {\\b c")]),
        CueFile("a reference in SRT", "1\n00:00:01,000 --> 00:00:02,000\ndon&#39;t\n", [(1, "don&#39;t")]),
        CueFile(
            "WebVTT with CRLF",
            "WEBVTT\r\n\r\n1\r\n00:01.000 --> 00:02.000\r\nOne\r\n\r\n00:03.000 --> 00:04.000\r\nTwo",
            [(1, "One"), (3, "Two")]),
        CueFile(
            "SRT with CRLF",
            "1\r\n00:00:01,000 --> 00:00:02,000\r\nOne\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nTwo\r\n",
            [(1, "One"), (3, "Two")]),
    ]

    /// H3. A fix for the files of other programs changes none of these.
    @Test(arguments: goodFiles) func filesThatReadWellStay(file: CueFile) throws { try file.check() }

    /// H3. A long run of open marks with no end mark stays, and the time grows with its size. A pattern that reads the
    /// rest of the run again from each mark takes many minutes.
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            ("WEBVTT\n\n00:01.000 --> 00:02.000\n", "<"), ("00:00:01,000 --> 00:00:02,000\n", "<"),
            ("00:00:01,000 --> 00:00:02,000\n", "{\\"),
        ])
    func aLongRunOfOpenMarksReadsOnce(head: String, mark: String) async {
        let run = String(repeating: mark, count: 200_000)
        let stays = await holdsBeforeCancel {
            try TranscriptFile(data: Data((head + run).utf8)).units.map(\.text) == [run]
        }
        #expect(stays)
    }

    static let whisperJSON = #"{"segments":[{"words":[{"word":"Olé","start":1,"end":2}]}]}"#
    static let podcastJSON = #"{"segments":[{"startTime":1,"endTime":2,"body":"Olé"}]}"#

    /// The bytes of `text`, after `mark`.
    static func bytes(_ text: String, _ encoding: String.Encoding, mark: [UInt8] = []) -> Data {
        Data(mark) + text.data(using: encoding)!
    }

    /// H4. A file in UTF-16 with its byte order mark reads as the same text in UTF-8.
    @Test(arguments: [whisperSRT, numberedVTT, whisperJSON, podcastJSON], [false, true])
    func utf16ReadsAsUTF8(text: String, bigEndian: Bool) throws {
        let data =
            bigEndian
            ? Self.bytes(text, .utf16BigEndian, mark: [0xFE, 0xFF])
            : Self.bytes(text, .utf16LittleEndian, mark: [0xFF, 0xFE])
        #expect(try TranscriptFile(data: data) == parse(text))
    }

    static let accented: String = whisperSRT.replacing("Hello", with: "Olé")
    static let asciiJSON = #"{"words":[{"word":"Hi","start":0,"end":1}]}"#
    static let otherEncodings: [(name: String, data: Data)] = [
        ("Windows-1252", bytes(accented, .windowsCP1252)),
        ("UTF-16 with no mark and an accent", bytes(accented, .utf16LittleEndian)),
        ("SRT in little endian", bytes(whisperSRT, .utf16LittleEndian)),
        ("SRT in big endian", bytes(whisperSRT, .utf16BigEndian)),
        ("WebVTT in little endian", bytes(numberedVTT, .utf16LittleEndian)),
        ("WebVTT in big endian", bytes(numberedVTT, .utf16BigEndian)),
        ("JSON in little endian", bytes(asciiJSON, .utf16LittleEndian)),
        ("JSON in big endian", bytes(asciiJSON, .utf16BigEndian)),
        ("UTF-32", bytes(whisperSRT, .utf32LittleEndian)),
        ("UTF-32 with its mark", bytes(whisperSRT, .utf32LittleEndian, mark: [0xFF, 0xFE, 0, 0])),
    ]

    /// H4. Each file in another encoding says so, also with only ASCII letters, where UTF-16 is valid UTF-8.
    @Test(arguments: otherEncodings) func theEncodingOfAFile(name: String, data: Data) {
        #expect(throws: TranscriptFileError.notUTF8, "\(name)") { try TranscriptFile(data: data) }
    }

    /// H4. A text that is no transcript keeps its reason, also in UTF-16.
    @Test func aReadableTextIsNotAnEncodingFault() {
        let text = "not a transcript"
        for data in [Data(text.utf8), Self.bytes(text, .utf16LittleEndian, mark: [0xFF, 0xFE])] {
            #expect(throws: TranscriptFileError.unreadable) { try TranscriptFile(data: data) }
        }
    }
}
