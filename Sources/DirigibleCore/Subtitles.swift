import Foundation

/// A text with its times on the timeline: a transcript unit, or units joined for a reader. It can have no length.
struct Cue: Hashable, Sendable {
    let start: Frames
    let end: Frames
    let text: String
}

/// Why a transcript gives no file.
public enum SubtitleError: Error, Hashable, Sendable {
    /// The session has no transcript.
    case noTranscript
    /// More than one transcript, and none was named.
    case severalTranscripts([Int])
    /// No transcript has this number.
    case unknownTranscript(Int)
    /// The file of this transcript did not load.
    case notLoaded(Int)
    /// The transcript has no word on the timeline, or a subtitle file has no subtitle with a length.
    case noCue
}

extension Session {
    /// The units of a transcript in timeline order, also those with no length (decision 0061).
    /// `number` nil picks the only transcript. One unit at one start on two tracks (one file on
    /// both) is one cue, with the later end. An empty list throws `.noCue`.
    func units(ofTranscript number: Int?) throws(SubtitleError) -> [SpokenUnit] {
        let ids = transcripts.keys.sorted()
        let id: TranscriptID
        if let number {
            guard let found = ids.first(where: { $0.number == number }) else { throw .unknownTranscript(number) }
            id = found
        } else {
            guard let only = ids.first else { throw .noTranscript }
            guard ids.count == 1 else { throw .severalTranscripts(ids.map(\.number)) }
            id = only
        }
        guard transcripts[id]?.words != nil else { throw .notLoaded(id.number) }
        var units: [(word: WordID, start: Frames, end: Frames, text: String)] = []
        for word in words() where word.occurrence.word.transcript == id {
            let (start, end) = (word.range.lowerBound, word.range.upperBound)
            if let last = units.last, last.word == word.occurrence.word, last.start == start {
                units[units.count - 1].end = max(last.end, end)
            } else {
                units.append((word.occurrence.word, start, end, word.text))
            }
        }
        guard !units.isEmpty else { throw .noCue }
        return units.map {
            SpokenUnit(
                transcript: $0.word.transcript, voice: Voice(track: nil, speaker: nil),
                cue: Cue(start: $0.start, end: $0.end, text: $0.text))
        }
    }

    /// The file text of a transcript, and the count of subtitles left out because they have no
    /// length (0 for text): the one owner of the text of `dirigible transcript export`,
    /// `transcript_export`, and File > Export Transcript. `number` nil picks the only transcript.
    public func transcriptFile(ofTranscript number: Int?, as form: TranscriptForm) throws(SubtitleError) -> (
        text: String, left: Int
    ) {
        let units = try units(ofTranscript: number)
        switch form {
        case .text:
            return (SpeakerSubtitles(joining: units, eachWord: false, sampleRate: sampleRate).text, 0)
        case .subtitles(let format, let eachWord):
            let subtitles = SpeakerSubtitles(joining: units, eachWord: eachWord, sampleRate: sampleRate).subtitles
            let shown = subtitles.filter { $0.cue.end > $0.cue.start }
            guard !shown.isEmpty else { throw .noCue }
            return (format.text(shown, eachWord: eachWord, sampleRate: sampleRate), subtitles.count - shown.count)
        }
    }
}

/// What Export Transcript writes.
public enum TranscriptForm: Hashable, Sendable {
    /// SRT or WebVTT. With `eachWord`, one subtitle for each stored word or cue; else readable subtitles.
    case subtitles(SubtitleFormat, eachWord: Bool)
    /// Plain text with paragraphs.
    case text

    /// The form of an extension in any case, or nil. `srt` and `vtt` give readable subtitles, and `txt` gives text.
    public init?(pathExtension: String) {
        if let format = SubtitleFormat(pathExtension: pathExtension) {
            self = .subtitles(format, eachWord: false)
        } else if pathExtension.lowercased() == "txt" {
            self = .text
        } else {
            return nil
        }
    }

    /// The extension of a file of this form, in lower case.
    public var pathExtension: String {
        switch self {
        case .subtitles(let format, _): format.pathExtension
        case .text: "txt"
        }
    }
}

/// A subtitle file form, from the extension of its path.
public enum SubtitleFormat: Sendable, CaseIterable {
    case srt, vtt

    /// The extension of a file of this form, in lower case.
    var pathExtension: String {
        switch self {
        case .srt: "srt"
        case .vtt: "vtt"
        }
    }

    /// The characters of a line of joined words: the Podcast Namespace limits.
    var lineWidth: Int { self == .srt ? ReadableSubtitles.lineWidth : 2 * ReadableSubtitles.lineWidth + 1 }

    /// The form of an extension in any case, or nil.
    init?(pathExtension: String) {
        guard let format = Self.allCases.first(where: { $0.pathExtension == pathExtension.lowercased() }) else {
            return nil
        }
        self = format
    }

    /// The file text: UTF-8 with LF line ends, subtitles in the order given, times in whole
    /// milliseconds (half away from zero), hours of 2 digits or more, and an end after the start. A
    /// subtitle has at most two lines; with `eachWord`, its text keeps its lines.
    /// SRT numbers the subtitles from 1 and has a comma before the milliseconds. "Name: " starts the text at a
    /// change of speaker, and at a text that a reader could take for a name and a colon. WebVTT has a `WEBVTT`
    /// line, a dot, and a voice tag in each subtitle with a name, and escapes `&`, `<`, and `>` in the text and in
    /// the name. `-->` in a text or a name becomes `->`.
    func text(_ subtitles: [SpeakerSubtitles.Subtitle], eachWord: Bool, sampleRate: Int) -> String {
        let separator = self == .srt ? "," : "."
        func clock(_ milliseconds: Int) -> String {
            String(
                format: "%02d:%02d:%02d%@%03d", milliseconds / 3_600_000, milliseconds / 60_000 % 60,
                milliseconds / 1000 % 60, separator, milliseconds % 1000)
        }
        func milliseconds(_ frames: Frames) -> Int {
            Int((Double(frames.count) * 1000 / Double(sampleRate)).rounded())
        }
        func escaped(_ text: String) -> String {
            text.replacing("-->", with: "->")
                .replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
        }
        var blocks: [String] = self == .vtt ? ["WEBVTT"] : []
        var last: SpeakerName?
        for (index, subtitle) in subtitles.enumerated() {
            let (cue, speaker) = (subtitle.cue, subtitle.voice.speaker)
            let start = milliseconds(cue.start)
            let end = max(milliseconds(cue.end), start + 1)
            let times = "\(clock(start)) --> \(clock(end))\n"
            func lines(prefix: String) -> String {
                eachWord
                    ? prefix + cue.text
                    : ReadableSubtitles.twoLines(of: cue.text, width: lineWidth, prefix: prefix)
                        .joined(separator: "\n")
            }
            switch self {
            case .srt:
                let hasColon = cue.text.contains(": ") || cue.text.hasSuffix(":")
                var name = ""
                if let speaker, speaker != last || hasColon { name = "\(speaker.text): " }
                blocks.append("\(index + 1)\n" + times + lines(prefix: name).replacing("-->", with: "->"))
            case .vtt:
                let tag = speaker.map { "<v \(escaped($0.text))>" } ?? ""
                blocks.append(times + tag + escaped(lines(prefix: "")))
            }
            last = speaker
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }
}
