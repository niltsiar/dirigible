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

    /// H7 of run release-10-hardening: an arrow of any length in a text makes no second timing line in SRT, so the
    /// text reads back.
    @Test(arguments: [("--->", "->"), ("a ---> b", "a -> b"), ("a -----> b --> c", "a -> b -> c")], [false, true])
    func theArrowInSRTText(text: (typed: String, written: String), eachWord: Bool) throws {
        let srt = try file(whisper([(text.typed, [])]), as: .subtitles(.srt, eachWord: eachWord))

        #expect(srt == "1\n00:00:00,000 --> 00:00:00,300\n\(text.written)\n")
        #expect(try TranscriptFile(data: Data(srt.utf8)).units.map(\.text) == [text.written])
    }

    /// H7. A long run of dashes with no arrow stays in SRT, and the time of the export grows with its size.
    @Test(.timeLimit(.minutes(1))) func aLongRunOfDashesExportsOnce() async {
        let run = String(repeating: "-", count: 200_000)
        let stays = await holdsBeforeCancel {
            try file(whisper([(run, [])])) == "1\n00:00:00,000 --> 00:00:00,300\n\(run)\n"
        }
        #expect(stays)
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

        let all = try file(nil, of: session)
        #expect(
            all.text
                == "1\n00:00:00,208 --> 00:00:00,417\nhost: one\n\n2\n00:00:01,042 --> 00:00:01,250\nother\n"
                && all.left == 1)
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

    /// A session with one word of transcript 1 on "host" and one of transcript 2 on "guest", and a track "music".
    func twoSpeakers() throws -> Session {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        try session.place(Clip(id: "G", file: "g", start: 0, offset: 0, length: 100_000), on: "guest")
        try session.addTrack("music", name: "music", layout: .mono)
        session.addWords([(1, 10_000..<20_000, "one")], file: "h")
        session.addWords([(1, 30_000..<40_000, "two")], file: "g", transcript: 2)
        return session
    }

    /// C9, C10, and C12. The transcripts that count, and the tracks that the panel and the warning show. The names of
    /// the panel are the names in the file, also when the words of one file show on two tracks. No heard word and a
    /// transcript that did not load are refused.
    @Test func theTracksOfAllTranscripts() throws {
        let session = try twoSpeakers()
        func numbers(_ session: Session) -> [Int] { session.transcriptsOnTimeline.map { $0.id.number } }
        func refusal(_ session: Session) -> SubtitleError? {
            do throws(SubtitleError) { _ = try session.transcriptFile(ofTranscript: nil, as: .text) } catch {
                return error
            }
            return nil
        }
        func names(_ session: Session) throws -> Set<String> {
            let text = try session.transcriptFile(ofTranscript: nil, as: .text, speakers: true).text
            return Set(text.split(separator: "\n").filter { $0.contains(": ") }.map { String($0.prefix { $0 != ":" }) })
        }
        #expect(numbers(session) == [1, 2])
        #expect(session.transcriptTracks() == TranscriptTracks(heard: 2, speakers: ["host", "guest"], unheard: 0))

        var oneName = session
        try oneName.renameTrack("guest", to: " host:")
        #expect(oneName.transcriptTracks() == TranscriptTracks(heard: 2, speakers: ["host"], unheard: 0))

        var muted = session
        try muted.setMuted(true, tracks: ["guest", "music"])
        #expect(muted.transcriptTracks() == TranscriptTracks(heard: 1, speakers: ["host"], unheard: 1))

        var shared = session
        try shared.place(Clip(id: "M", file: "h", start: 0, offset: 0, length: 100_000), on: "music")
        #expect(shared.transcriptTracks() == TranscriptTracks(heard: 2, speakers: ["host", "guest"], unheard: 0))

        var firstMuted = shared
        try firstMuted.setMuted(true, tracks: ["host"])
        #expect(firstMuted.transcriptTracks() == TranscriptTracks(heard: 2, speakers: ["guest", "music"], unheard: 1))

        var partLost = shared
        partLost.addWords([(2, 50_000..<60_000, "three")], file: "h")
        try partLost.clear(45_000..<70_000, on: ["host"])
        #expect(
            partLost.transcriptTracks() == TranscriptTracks(heard: 3, speakers: ["host", "guest", "music"], unheard: 0))

        var split = session
        try split.addFile(AudioFile(id: "s", path: "s.wav", layout: .stereo, length: 1_000_000))
        try split.addTrack("pair", name: "pair", layout: .stereo)
        try split.place(Clip(id: "S", file: "s", start: 0, offset: 0, length: 100_000), on: "pair")
        split.addWords([(2, 60_000..<70_000, "three")], file: "s")
        split.addWords([(2, 80_000..<90_000, "four")], file: "s", transcript: 2)
        let run = try #require(split.clipRuns(of: ["S"]).first)
        _ = try split.splitStereo([MonoPair(run: run, leftStem: "s L", rightStem: "s R")], names: ("L", "R"))
        #expect(
            split.transcriptTracks() == TranscriptTracks(heard: 3, speakers: ["host", "guest", "pair L"], unheard: 0))

        for session in [session, oneName, muted, shared, firstMuted, partLost, split] {
            let tracks = try #require(session.transcriptTracks())
            #expect(try names(session) == Set(tracks.speakers))
        }

        var one = shared
        try one.clear(20_000..<50_000, on: ["guest"])
        #expect(one.transcriptTracks() == nil)
        #expect(try names(one) == ["host"])

        var unheard = session
        try unheard.setSoloed(true, tracks: ["music"])
        #expect(unheard.transcriptTracks() == TranscriptTracks(heard: 0, speakers: [], unheard: 2))
        #expect(refusal(unheard) == .noHeardWord)

        var hidden = session
        try hidden.clear(20_000..<50_000, on: ["guest"])
        #expect(numbers(hidden) == [1] && hidden.transcriptTracks() == nil && refusal(hidden) == nil)

        var unloaded = session
        unloaded.transcripts[TranscriptID(2)]?.words = nil
        #expect(numbers(unloaded) == [1, 2])
        #expect(unloaded.transcriptTracks() == TranscriptTracks(heard: 1, speakers: ["host"], unheard: 0))
        #expect(refusal(unloaded) == .notLoaded(2, name: "t2"))
    }

    /// C4 of run 2026-12-29-speaker-names. A subtitle that is left out does not count as the one before.
    @Test func aSubtitleLeftOutChangesNoSpeaker() throws {
        var session = try twoSpeakers()
        session.addWords([(2, 50_000..<60_000, "three")], file: "h")
        session.addWords([(1, 30_000..<30_000, "none")], file: "g", transcript: 3)
        session.transcripts[TranscriptID(2)] = nil

        let file = try session.transcriptFile(ofTranscript: nil, as: .subtitles(.srt, eachWord: true))

        #expect(
            file.text
                == "1\n00:00:00,208 --> 00:00:00,417\nhost: one\n\n2\n00:00:01,042 --> 00:00:01,250\nthree\n")
        #expect(file.left == 1)
    }
}
