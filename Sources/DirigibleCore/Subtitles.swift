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
    /// No transcript has this number.
    case unknownTranscript(Int)
    /// The file of this transcript did not load.
    case notLoaded(Int, name: String)
    /// No transcript has a word on the timeline, or a subtitle file has no subtitle with a length.
    case noCue
    /// Each track with a word is muted or not soloed.
    case noHeardWord
}

/// The tracks with words, for a file of all transcripts.
public struct TranscriptTracks: Hashable, Sendable {
    /// The count of the tracks with a word in the file.
    public let heard: Int
    /// The names of these tracks as speakers, each one time, in track order.
    public let speakers: [String]
    /// The count of the tracks with words that are muted or not soloed.
    public let unheard: Int
}

extension Session {
    /// The transcripts with a word on the timeline, by ID, and those whose file did not load, because nobody can
    /// know their words. The one count for the names, the mute rule, and the panel.
    public var transcriptsOnTimeline: [(id: TranscriptID, name: String)] {
        let shown = Set(tracks.flatMap { shownAnchors(on: $0).map(\.transcript) })
        return transcripts.values.filter { $0.words == nil || shown.contains($0.id) }.sorted { $0.id < $1.id }
            .map { ($0.id, $0.name) }
    }

    /// Nil with fewer than two `transcriptsOnTimeline`.
    public func transcriptTracks() -> TranscriptTracks? {
        let ids = Set(transcriptsOnTimeline.map(\.id))
        guard ids.count >= 2 else { return nil }
        let spoken = Set(tracks.filter { !shownAnchors(on: $0).isEmpty }.map(\.id))
        let inFile = Set(fileWords(of: ids).map(\.word.track))
        let heard = tracks.filter { inFile.contains($0.id) }
        var speakers: [String] = []
        for track in heard {
            if let name = SpeakerName(track: track.name)?.text, !speakers.contains(name) { speakers.append(name) }
        }
        return TranscriptTracks(heard: heard.count, speakers: speakers, unheard: unheardCount(in: spoken))
    }

    /// The words of `ids` that a file has, in timeline order, each with its end in the file. With two or more
    /// transcripts, only the tracks that you hear give words. One word at one start on two tracks (one file on both)
    /// is one word of the first of them, with the later end.
    private func fileWords(of ids: Set<TranscriptID>) -> [(word: SpokenWord, end: Frames)] {
        var shown: [(word: SpokenWord, end: Frames)] = []
        for word in words(on: ids.count >= 2 ? heardTracks(in: nil).map(\.id) : nil)
        where ids.contains(word.occurrence.word.transcript) {
            let end = word.range.upperBound
            if let last = shown.last, last.word.occurrence.word == word.occurrence.word,
                last.word.range.lowerBound == word.range.lowerBound
            {
                shown[shown.count - 1].end = max(last.end, end)
            } else {
                shown.append((word, end))
            }
        }
        return shown
    }

    /// The units of a transcript in timeline order, also those with no length (decision 0061). `number` nil takes all
    /// `transcriptsOnTimeline`. With two or more, `speakers` nil gives the names. `fileWords(of:)` picks the words. An
    /// empty list throws `.noCue` or `.noHeardWord`.
    func units(ofTranscript number: Int?, speakers: Bool? = nil) throws(SubtitleError) -> [SpokenUnit] {
        let ids: Set<TranscriptID>
        if let number {
            guard let id = transcripts.keys.first(where: { $0.number == number }) else {
                throw .unknownTranscript(number)
            }
            ids = [id]
        } else {
            guard !transcripts.isEmpty else { throw .noTranscript }
            ids = Set(transcriptsOnTimeline.map(\.id))
        }
        if let missing = transcriptsNotLoaded.first(where: { ids.contains($0.id) }) {
            throw .notLoaded(missing.id.number, name: missing.name)
        }
        let isSeveral = ids.count >= 2
        let hasNames = speakers ?? isSeveral
        let voices = tracks.map { track in
            Voice(
                track: hasNames || isSeveral ? track.id : nil,
                speaker: hasNames ? SpeakerName(track: track.name) : nil)
        }
        let voiceOf = Dictionary(uniqueKeysWithValues: zip(tracks.map(\.id), voices))
        let shown = fileWords(of: ids)
        guard !shown.isEmpty else { throw isSeveral ? SubtitleError.noHeardWord : SubtitleError.noCue }
        return shown.map { word, end in
            SpokenUnit(
                transcript: word.occurrence.word.transcript, voice: voiceOf[word.track]!,
                cue: Cue(start: word.range.lowerBound, end: end, text: word.text))
        }
    }

    /// The file text, and the count of subtitles left out because they have no length (0 for text): the
    /// one owner of the text of `dirigible transcript export`, `transcript_export`, and File > Export
    /// Transcript. `units(ofTranscript:speakers:)` has the rules of `number` and `speakers`.
    public func transcriptFile(ofTranscript number: Int?, as form: TranscriptForm, speakers: Bool? = nil)
        throws(SubtitleError) -> (text: String, left: Int)
    {
        let units = try units(ofTranscript: number, speakers: speakers)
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
    /// SRT, WebVTT, or JSON. With `eachWord`, one subtitle for each stored word or cue; else readable subtitles.
    case subtitles(SubtitleFormat, eachWord: Bool)
    /// Plain text with paragraphs.
    case text

    /// The form of an extension in any case, or nil. `srt`, `vtt`, and `json` give readable subtitles, and `txt` gives
    /// text.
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
    /// The transcript of Podcasting 2.0.
    case json

    /// The extension of a file of this form, in lower case.
    var pathExtension: String {
        switch self {
        case .srt: "srt"
        case .vtt: "vtt"
        case .json: "json"
        }
    }

    /// The characters of a line of joined words in SRT and WebVTT: the Podcast Namespace limits.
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
    /// JSON has one segment on a line for each subtitle, with its times in seconds, and its text on one line and not
    /// changed.
    func text(_ subtitles: [SpeakerSubtitles.Subtitle], eachWord: Bool, sampleRate: Int) -> String {
        switch self {
        case .srt, .vtt: blockText(subtitles, eachWord: eachWord, sampleRate: sampleRate)
        case .json: Self.jsonText(subtitles, sampleRate: sampleRate)
        }
    }

    /// The text of SRT and WebVTT.
    private func blockText(_ subtitles: [SpeakerSubtitles.Subtitle], eachWord: Bool, sampleRate: Int) -> String {
        let separator = self == .srt ? "," : "."
        func clock(_ milliseconds: Int) -> String {
            String(
                format: "%02d:%02d:%02d%@%03d", milliseconds / 3_600_000, milliseconds / 60_000 % 60,
                milliseconds / 1000 % 60, separator, milliseconds % 1000)
        }
        func escaped(_ text: String) -> String {
            text.replacing("-->", with: "->")
                .replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
        }
        var blocks: [String] = self == .vtt ? ["WEBVTT"] : []
        var last: SpeakerName?
        for (index, subtitle) in subtitles.enumerated() {
            let (cue, speaker) = (subtitle.cue, subtitle.voice.speaker)
            let (start, end) = Self.milliseconds(of: cue, sampleRate: sampleRate)
            let times = "\(clock(start)) --> \(clock(end))\n"
            func lines(prefix: String) -> String {
                eachWord
                    ? prefix + cue.text
                    : ReadableSubtitles.twoLines(of: cue.text, width: lineWidth, prefix: prefix)
                        .joined(separator: "\n")
            }
            if self == .srt {
                let hasColon = cue.text.contains(": ") || cue.text.hasSuffix(":")
                var name = ""
                if let speaker, speaker != last || hasColon { name = "\(speaker.text): " }
                // A replace of "-->" alone leaves one in "--->". The ">" is optional, so one match reads a run of "-".
                let text = lines(prefix: name).replacing(/-{2,}>?/) { $0.output.last == ">" ? "->" : $0.output }
                blocks.append("\(index + 1)\n" + times + text)
            } else {
                let tag = speaker.map { "<v \(escaped($0.text))>" } ?? ""
                blocks.append(times + tag + escaped(lines(prefix: "")))
            }
            last = speaker
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// The start and the end of `cue`, with the end 1 ms or more after the start.
    private static func milliseconds(of cue: Cue, sampleRate: Int) -> (start: Int, end: Int) {
        func milliseconds(_ frames: Frames) -> Int {
            Int((Double(frames.count) * 1000 / Double(sampleRate)).rounded())
        }
        let start = milliseconds(cue.start)
        return (start, max(milliseconds(cue.end), start + 1))
    }

    /// A segment of the Podcasting 2.0 transcript, with its times in seconds. A nil `speaker` leaves the key out.
    private struct JSONSegment: Encodable {
        let speaker: String?
        let startTime: Double
        let endTime: Double
        let body: String
    }

    private static func jsonText(_ subtitles: [SpeakerSubtitles.Subtitle], sampleRate: Int) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rows = subtitles.map { subtitle in
            let (start, end) = milliseconds(of: subtitle.cue, sampleRate: sampleRate)
            let segment = JSONSegment(
                speaker: subtitle.voice.speaker?.text, startTime: Double(start) / 1000, endTime: Double(end) / 1000,
                body: subtitle.cue.text)
            // An encode of finite numbers and strings does not fail.
            return String(decoding: try! encoder.encode(segment), as: UTF8.self)
        }
        return "{\"version\":\"1.0.0\",\"segments\":[\n" + rows.joined(separator: ",\n") + "\n]}\n"
    }
}
