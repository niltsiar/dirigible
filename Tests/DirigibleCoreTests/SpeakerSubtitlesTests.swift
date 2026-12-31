import Foundation
import Testing

@testable import DirigibleCore

private let kana = String(repeating: "あいうえおかきくけこ", count: 4)
private let longName = String(repeating: "I", count: 40)

/// The subtitles of several voices, and the names in each form (decision 0061, criteria C2 to C7 of run
/// 2026-12-29-speaker-names).
struct SpeakerSubtitlesTests {
    /// A unit with its times in milliseconds. `track` is the name of its track, or "<name>#2" for one more track with
    /// that name.
    typealias Unit = (start: Int, end: Int, text: String, transcript: Int, track: String)

    /// The words of `text` with 300 ms each, from `start`.
    static func say(_ text: String, at start: Int, _ transcript: Int, _ track: String) -> [Unit] {
        text.split(separator: " ").enumerated().map { index, word in
            (start + index * 300, start + index * 300 + 300, String(word), transcript, track)
        }
    }

    /// `units` in the order of `Session.words`.
    static func inOrder(_ units: [Unit]) -> [Unit] {
        units.enumerated().sorted {
            ($0.element.start, $0.element.transcript, $0.offset) < ($1.element.start, $1.element.transcript, $1.offset)
        }.map(\.element)
    }

    /// The list of an export of all transcripts, or with `several` false of one transcript.
    static func list(_ units: [Unit], names: Bool = true, several: Bool = true, eachWord: Bool = false)
        -> SpeakerSubtitles
    {
        let spoken = inOrder(units).map { unit -> SpokenUnit in
            let voice = Voice(
                track: names || several ? TrackID(unit.track) : nil,
                speaker: names ? SpeakerName(track: unit.track.replacing("#2", with: "")) : nil)
            let cue = Cue(start: Frames(unit.start * 48), end: Frames(unit.end * 48), text: unit.text)
            return SpokenUnit(transcript: TranscriptID(unit.transcript), voice: voice, cue: cue)
        }
        return SpeakerSubtitles(joining: spoken, eachWord: eachWord, sampleRate: 48_000)
    }

    static func file(_ format: SubtitleFormat, _ units: [Unit], eachWord: Bool = false) -> String {
        format.text(list(units, eachWord: eachWord).subtitles, eachWord: eachWord, sampleRate: 48_000)
    }

    /// Each subtitle as "<start ms> <end ms> <name>: <text>".
    static func rows(_ list: SpeakerSubtitles) -> [String] {
        list.subtitles.map { row in
            let (start, end) = (row.cue.start.count / 48, row.cue.end.count / 48)
            return "\(start) \(end) \(row.voice.speaker?.text ?? "-"): \(row.cue.text)"
        }
    }

    /// The text of each subtitle of an SRT file, with its line breaks.
    static func texts(ofSRT file: String) -> [String] {
        file.dropLast().components(separatedBy: "\n\n").map { block in
            block.components(separatedBy: "\n").dropFirst(2).joined(separator: "\n")
        }
    }

    static let talk =
        say("We bought one microphone and two chairs, and then we had to find a room with no echo.", at: 0, 1, "Ana")
        + say("Mm-hm.", at: 2500, 2, "Luis") + say("Where was it?", at: 5600, 2, "Luis")

    /// C2. A word of one person during the speech of another one splits no subtitle and changes no time.
    @Test func eachVoiceKeepsItsWords() {
        #expect(
            Self.rows(Self.list(Self.talk)) == [
                "0 2100 Ana: We bought one microphone and two chairs,",
                "2100 5400 Ana: and then we had to find a room with no echo.",
                "2500 2800 Luis: Mm-hm.",
                "5600 6500 Luis: Where was it?",
            ])
    }

    /// C2. The words of one track join in timeline order from each transcript: after a paste, after a move of a clip
    /// from another track, and beside the cues of a file, where a short cue stays alone.
    @Test func aPastedWordStaysInItsSentence() {
        let forty: [Unit] = [(900, 1250, "FORTY", 2, "Host")]
        let price =
            Self.say("The price is", at: 0, 1, "Host") + forty + Self.say("dollars a month.", at: 1250, 1, "Host")
        let cues: [Unit] = [(0, 1500, "Hello to you.", 1, "Host"), (1500, 1900, "Yes.", 1, "Host")]

        let paste = Self.list(price)
        let move = Self.list(price + Self.say("Yes, it is.", at: 4000, 2, "Guest"))
        let file = Self.list(cues + Self.say("and then we had one old chair here", at: 1900, 2, "Host"))

        #expect(Self.rows(paste) == ["0 2150 Host: The price is FORTY dollars a month."])
        #expect(paste.text == "Host: The price is FORTY dollars a month.\n")
        #expect(
            Self.rows(move) == [
                "0 2150 Host: The price is FORTY dollars a month.", "4000 4900 Guest: Yes, it is.",
            ])
        #expect(move.text == "Host: The price is FORTY dollars a month.\n\nGuest: Yes, it is.\n")
        #expect(
            Self.rows(file) == [
                "0 1500 Host: Hello to you.", "1500 1900 Host: Yes.",
                "1900 4300 Host: and then we had one old chair here",
            ])
        #expect(file.text == "Host: Hello to you. Yes. and then we had one old chair here\n")
    }

    /// C4. The name is at a change of speaker, and at a text with a colon that a reader takes for a name.
    @Test func theNamesInSRT() {
        #expect(
            Self.file(.srt, Self.talk)
                == "1\n00:00:00,000 --> 00:00:02,100\nAna: We bought one microphone\nand two chairs,\n\n"
                + "2\n00:00:02,100 --> 00:00:05,400\nand then we had to find a room\nwith no echo.\n\n"
                + "3\n00:00:02,500 --> 00:00:02,800\nLuis: Mm-hm.\n\n"
                + "4\n00:00:05,600 --> 00:00:06,500\nWhere was it?\n")
        let colons: [Unit] = [
            (0, 1000, "We saw it all.", 1, "Ana"), (1000, 2000, "He said: buy it.", 1, "Ana"),
            (2000, 3000, "And then:", 1, "Ana"), (3000, 4000, "We left at 10:30 today.", 1, "Ana"),
            (4000, 5000, "Why is that?", 2, "Luis"),
        ]
        #expect(
            Self.texts(ofSRT: Self.file(.srt, colons)) == [
                "Ana: We saw it all.", "Ana: He said: buy it.", "Ana: And then:", "We left at 10:30 today.",
                "Luis: Why is that?",
            ])
    }

    /// C4. Line 1 of a subtitle with a name has the whole name and the start of the text.
    @Test(
        arguments: [
            ("Ana", kana, false, "Ana: \(kana.prefix(27))\n\(kana.suffix(13))"),
            (longName, kana, false, "\(longName): あ\n\(kana.dropFirst())"),
            (longName, "I think that we can do it today", false, "\(longName): I\nthink that we can do it today"),
            (
                "Built-in Microphone Left Channel", "I think that we can do it today", false,
                "Built-in Microphone Left Channel: I\nthink that we can do it today"
            ),
            (longName, "I think that we can do it today", true, "\(longName): I think that we can do it today"),
        ] as [(String, String, Bool, String)])
    func lineOneHasTheNameAndText(name: String, text: String, eachWord: Bool, expected: String) {
        let file = Self.file(.srt, [(0, 300, "Yes.", 1, "Luis"), (1000, 3000, text, 2, name)], eachWord: eachWord)
        #expect(Self.texts(ofSRT: file) == ["Luis: Yes.", expected])
    }

    /// C5. Each WebVTT subtitle has a voice tag, and the name has references.
    @Test func theVoiceTags() {
        #expect(
            Self.file(.vtt, Self.talk)
                == "WEBVTT\n\n00:00:00.000 --> 00:00:02.100\n<v Ana>We bought one microphone and two chairs,\n\n"
                + "00:00:02.100 --> 00:00:05.400\n<v Ana>and then we had to find a room with no echo.\n\n"
                + "00:00:02.500 --> 00:00:02.800\n<v Luis>Mm-hm.\n\n"
                + "00:00:05.600 --> 00:00:06.500\n<v Luis>Where was it?\n")
        #expect(
            Self.file(.vtt, [(0, 300, "1<2", 1, "R&B <live>"), (300, 600, "Yes.", 1, "R&B <live>")], eachWord: true)
                == "WEBVTT\n\n00:00:00.000 --> 00:00:00.300\n<v R&amp;B &lt;live&gt;>1&lt;2\n\n"
                + "00:00:00.300 --> 00:00:00.600\n<v R&amp;B &lt;live&gt;>Yes.\n")
    }

    /// C2 of run transcript-json. When two people talk at the same time, each word has its own speaker and times.
    @Test func theJSONOfOverlappingWords() {
        let units = Self.say("One two.", at: 1000, 1, "Ana") + Self.say("Yes.", at: 1150, 2, "Luis")

        #expect(
            Self.file(.json, units, eachWord: true) == """
                {"version":"1.0.0","segments":[
                {"body":"One","endTime":1.3,"speaker":"Ana","startTime":1},
                {"body":"Yes.","endTime":1.45,"speaker":"Luis","startTime":1.15},
                {"body":"two.","endTime":1.6,"speaker":"Ana","startTime":1.3}
                ]}

                """)
    }

    /// C3 of run transcript-json. A JSON parser gives each text back on one line, a subtitle shorter than 1 ms ends
    /// 1 ms after its start, and a file with no names has no `speaker`.
    @Test func theJSONTextComesBackEqual() throws {
        let texts = [#"He said "1/2 \ 3" --> é <b>"#, String(repeating: "word ", count: 20) + "end."]
        let units: [Unit] = texts.enumerated().map { ($0 * 2000, $0 * 2000 + 1000, $1, 1, "Ana") }
        let short = SpeakerSubtitles.Subtitle(
            voice: Voice(track: nil, speaker: nil), cue: Cue(start: 480_000, end: 480_010, text: "Oh."))
        let subtitles = Self.list(units, names: false).subtitles + [short]

        let text = SubtitleFormat.json.text(subtitles, eachWord: false, sampleRate: 48_000)

        let file = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let segments = try #require(file["segments"] as? [[String: Any]])
        #expect(segments.compactMap { $0["body"] as? String } == texts + ["Oh."])
        #expect(segments.last?["startTime"] as? Double == 10)
        #expect(segments.last?["endTime"] as? Double == 10.001)
        #expect(segments.allSatisfy { $0["speaker"] == nil }, "no segment has a speaker")
    }

    /// C6. A word of another person comes after the sentence that it falls into. A sentence ends at an end mark, at a
    /// pause of 1.5 s, and at 300 characters.
    @Test func aSentenceStaysWhole() {
        func text(_ first: String, next: String = "and that is it.", pause: Int = 0) -> String {
            Self.list([
                (0, 1000, first, 1, "Ana"), (500, 800, "Mm-hm.", 2, "Luis"),
                (1000 + pause, 3000 + pause, next, 1, "Ana"),
            ]).text
        }
        let long = String(String(repeating: "word ", count: 60).prefix(299))

        #expect(
            Self.list(Self.talk).text
                == "Ana: We bought one microphone and two chairs, and then we had to find a room with no echo.\n\n"
                + "Luis: Mm-hm.\n\nWhere was it?\n")
        #expect(text(long) == "Ana: \(long) and that is it.\n\nLuis: Mm-hm.\n")
        #expect(text("a" + long) == "Ana: a\(long)\n\nLuis: Mm-hm.\n\nAna: and that is it.\n")
        #expect(text("We had one", pause: 1499) == "Ana: We had one and that is it.\n\nLuis: Mm-hm.\n")
        #expect(text("We had one", pause: 1500) == "Ana: We had one\n\nLuis: Mm-hm.\n\nAna: and that is it.\n")
        #expect(text("We had one.", next: "And two.") == "Ana: We had one.\n\nLuis: Mm-hm.\n\nAna: And two.\n")
    }

    /// C7. A track name breaks no line and adds no false name in SRT, WebVTT, and text.
    @Test(arguments: [
        ("Ana\nLuis", "Ana Luis: ", "<v Ana Luis>", "Ana Luis: "),
        ("  Ana \u{2028} Luis ", "Ana Luis: ", "<v Ana Luis>", "Ana Luis: "),
        ("Mic: 1", "Mic 1: ", "<v Mic 1>", "Mic 1: "),
        ("A --> B", "A -> B: ", "<v A -&gt; B>", "A --> B: "),
        ("A ---> B", "A -> B: ", "<v A --&gt; B>", "A ---> B: "),
        ("", "", "", ""), ("  ", "", "", ""), (":", "", "", ""), (" : :", "", "", ""),
    ]) func theNamesOfTracks(name: String, srt: String, vtt: String, text: String) {
        let units = Self.say("Hello there.", at: 0, 1, name)

        #expect(Self.file(.srt, units) == "1\n00:00:00,000 --> 00:00:00,600\n\(srt)Hello there.\n")
        #expect(Self.file(.vtt, units) == "WEBVTT\n\n00:00:00.000 --> 00:00:00.600\n\(vtt)Hello there.\n")
        #expect(Self.list(units).text == "\(text)Hello there.\n")
    }

    /// C7. Two tracks with one name are one speaker, and their words never join.
    @Test func twoTracksWithOneName() {
        let units = Self.say("One two three.", at: 0, 1, "Ana") + Self.say("Four five six.", at: 300, 2, "Ana#2")

        #expect(Self.texts(ofSRT: Self.file(.srt, units)) == ["Ana: One two three.", "Four five six."])
        #expect(Self.list(units).text == "Ana: One two three.\n\nFour five six.\n")
    }

    /// C3. One transcript that shows on two tracks, 150 ms apart, is one group. C2: in an export of all, its words
    /// stay with their track, also with names off.
    @Test func oneTranscriptOnTwoTracks() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 48_000), on: "host")
        try session.place(Clip(id: "G", file: "h", start: 7_200, offset: 0, length: 48_000), on: "guest")
        session.addWords(
            [(1, 0..<14_400, "One"), (2, 14_400..<28_800, "two"), (3, 28_800..<43_200, "three.")], file: "h")
        func file(_ form: TranscriptForm) throws -> String {
            try session.transcriptFile(ofTranscript: 1, as: form).text
        }

        #expect(
            try file(.subtitles(.srt, eachWord: false))
                == "1\n00:00:00,000 --> 00:00:01,050\nOne One two two three. three.\n")
        #expect(
            try file(.subtitles(.vtt, eachWord: false))
                == "WEBVTT\n\n00:00:00.000 --> 00:00:01.050\nOne One two two three. three.\n")
        #expect(try file(.text) == "One One two two three. three.\n")
        #expect(
            Self.texts(ofSRT: try file(.subtitles(.srt, eachWord: true)))
                == ["One", "One", "two", "two", "three.", "three."])

        let units = Self.say("One two three.", at: 0, 1, "Ana") + Self.say("Four five six.", at: 150, 1, "Luis")
        #expect(Self.rows(Self.list(units)) == ["0 900 Ana: One two three.", "150 1050 Luis: Four five six."])
        #expect(
            Self.rows(Self.list(units, names: false)) == ["0 900 -: One two three.", "150 1050 -: Four five six."])
        #expect(
            Self.rows(Self.list(units, names: false, several: false)) == ["0 1050 -: One Four two five three. six."])
    }

    /// C9 of run correct-words. "alot" corrected to "a lot" keeps the count and the times of the subtitles.
    @Test func aCorrectedWordStaysInItsSubtitle() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 96_000), on: "host")
        let words = ["We", "had", "alot", "of", "fun."].enumerated().map { index, word in
            (index + 1, Frames(index * 14_400)..<Frames(index * 14_400 + 14_400), word)
        }
        session.addWords(words, file: "h")
        try session.correct([3], to: "a lot")
        func file(_ form: TranscriptForm) throws -> String {
            try session.transcriptFile(ofTranscript: 1, as: form).text
        }

        #expect(
            try file(.subtitles(.srt, eachWord: false))
                == "1\n00:00:00,000 --> 00:00:01,500\nWe had a lot of fun.\n")
        #expect(
            try file(.subtitles(.vtt, eachWord: false))
                == "WEBVTT\n\n00:00:00.000 --> 00:00:01.500\nWe had a lot of fun.\n")
        #expect(try file(.text) == "We had a lot of fun.\n")
    }

    /// C2. Seeded units of one to four tracks and three transcripts, with equal starts and overlaps.
    @Test func theWordsOfEachTrackStayInOrder() {
        for seed in UInt64(0)..<500 {
            var random = SplitMix(seed: seed)
            var start = 0
            let tracks = ["Ana", "Luis", "Ana#2", "Eva"].prefix(Int.random(in: 1...4, using: &random))
            let units = (0..<Int.random(in: 1...60, using: &random)).map { index -> Unit in
                start += [0, 0, 1, 40, 200, 700, 1600, 9000].randomElement(using: &random)!
                let length = [0, 1, 200, 900].randomElement(using: &random)!
                let tail = ["", "", ",", ".", " y"].randomElement(using: &random)!
                let transcript = Int.random(in: 1...3, using: &random)
                return (start, start + length, "w\(index)\(tail)", transcript, tracks.randomElement(using: &random)!)
            }
            let fault = Self.fault(of: units)
            #expect(fault == nil, "seed \(seed)")
        }
    }

    /// The first broken rule of the lists of `units`, or nil.
    static func fault(of units: [Unit]) -> String? {
        var expected: [TrackID?: [String]] = [:]
        for unit in inOrder(units) {
            let track: TrackID? = TrackID(unit.track)
            expected[track, default: []] += unit.text.split(separator: " ").map(String.init)
        }
        for eachWord in [false, true] {
            let (named, bare) = (list(units, eachWord: eachWord), list(units, names: false, eachWord: eachWord))
            guard named.subtitles.map(\.cue) == bare.subtitles.map(\.cue) else { return "the names change a subtitle" }
            let starts = named.subtitles.map(\.cue.start)
            guard zip(starts, starts.dropFirst()).allSatisfy({ $0 <= $1 }) else { return "a start goes back" }
            for rows in [named.subtitles, named.paragraphs, bare.paragraphs] {
                var words: [TrackID?: [String]] = [:]
                for row in rows {
                    words[row.voice.track, default: []] += row.cue.text.split(separator: " ").map(String.init)
                }
                guard words == expected else { return "a word is lost, doubled, or moved" }
            }
        }
        return nil
    }
}
