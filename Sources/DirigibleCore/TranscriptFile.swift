import Foundation

/// The refusal of a transcript file.
public enum TranscriptFileError: Error, Hashable, Sendable {
    /// The data is not WebVTT, not JSON of the Whisper or the Podcasting 2.0 shape, and has no SRT timing line.
    case unreadable
    /// No unit with a usable time and a text is left.
    case noTimedWord
}

/// A transcript file in seconds, parsed at the boundary (decision 0055): Whisper JSON
/// (`segments[].words[]`, a segment with no words as one unit, or a top-level `words` array),
/// Podcasting 2.0 JSON (`segments[].body`), WebVTT, or SRT (one unit per cue). Foundation only.
public struct TranscriptFile: Hashable, Sendable {
    public struct Unit: Hashable, Sendable {
        public let start: Double
        public let end: Double
        public let text: String
    }

    /// The units with a usable time and a text, in file order.
    public let units: [Unit]
    /// The count of units with no usable time: none (an unaligned WhisperX word), end before start,
    /// negative, or not finite. A unit with no length keeps its text, so a match finds it.
    public let untimed: Int
    /// True when a unit has no word times: WebVTT or SRT cues, a Whisper segment with no words, as a
    /// WhisperX segment that did not align, or Podcasting 2.0 JSON with a phrase in at least half of its
    /// segments. A cut removes such a unit whole.
    public let cues: Bool
    /// The count of the names of speakers in Podcasting 2.0 JSON. 0 for each other format.
    public let speakers: Int

    /// After an optional byte order mark, `WEBVTT` is WebVTT, and `{` or `[` after white space is JSON:
    /// Podcasting 2.0 when a segment has a `body`, else Whisper. Other text is SRT.
    public init(data: Data) throws(TranscriptFileError) {
        guard let text = String(data: data, encoding: .utf8) else { throw .unreadable }
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let raw: [(Double?, Double?, String)]
        let cues: Bool
        var speakers = 0
        if body.hasPrefix("WEBVTT") {
            (raw, cues) = (Self.cues(body), true)
        } else if let first = body.first(where: { !$0.isWhitespace }), "{[".contains(first) {
            if let podcast = try Self.podcast(data) {
                (raw, cues, speakers) = podcast
            } else {
                (raw, cues) = try Self.whisper(data)
            }
        } else {
            (raw, cues) = (try Self.srt(body), true)
        }
        var units: [Unit] = []
        var untimed = 0
        for (start, end, text) in raw {
            let text = Self.cleaned(text)
            guard !text.isEmpty else { continue }
            guard let start, let end, start.isFinite, end.isFinite, start >= 0, end >= start else {
                untimed += 1
                continue
            }
            units.append(Unit(start: start, end: end, text: text))
        }
        guard !units.isEmpty else { throw .noTimedWord }
        self.units = units
        self.untimed = untimed
        self.cues = cues
        self.speakers = speakers
    }

    /// The text with each run of white space as one space, no other control character, and no space
    /// at the edges, so it is storable in `session.xml`.
    private static func cleaned(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { $0.properties.isWhitespace || $0.isStorableInSession }
        return String(String.UnicodeScalarView(scalars)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Finds the key that only Podcasting 2.0 JSON has, and reads the type of no field.
    private struct PodcastKeys: Decodable {
        struct Segment: Decodable {
            enum CodingKeys: CodingKey { case body }
            let hasBody: Bool

            init(from decoder: any Decoder) throws {
                hasBody = try decoder.container(keyedBy: CodingKeys.self).contains(.body)
            }
        }
        let segments: [Segment]
    }

    private struct Podcast: Decodable {
        struct Segment: Decodable {
            let speaker: String?
            let startTime: Double?
            let endTime: Double?
            let body: String?
        }
        let segments: [Segment]
    }

    /// The units, true when they are cues, and the count of the speakers. Nil when no segment has a `body`.
    private static func podcast(_ data: Data) throws(TranscriptFileError) -> ([(Double?, Double?, String)], Bool, Int)?
    {
        guard let keys = try? JSONDecoder().decode(PodcastKeys.self, from: data),
            keys.segments.contains(where: \.hasBody)
        else { return nil }
        guard let segments = try? JSONDecoder().decode(Podcast.self, from: data).segments else { throw .unreadable }
        let starts = Set(segments.compactMap(\.startTime)).sorted()
        let nextStart = Dictionary(uniqueKeysWithValues: zip(starts, starts.dropFirst()))
        let isPhrase = segments.compactMap(\.body).filter { !$0.allSatisfy(\.isWhitespace) }.map(\.isPhrase)
        let cues = SpeakerSubtitles.areCues(isPhrase)
        /// A word with no end stops at the next start, but it takes no long pause: a cut of the word removes its range.
        func end(after start: Double) -> Double {
            let next = nextStart[start] ?? start
            return cues ? next : min(next, start + 1.5)
        }
        var runs: [(speaker: String?, words: [Whisper.Word])] = []
        // Some files have each space as a segment of its own.
        var space = ""
        for segment in segments {
            let body = segment.body ?? ""
            guard !body.allSatisfy(\.isWhitespace) else {
                space += body
                continue
            }
            let word = Whisper.Word(
                word: space + body, start: segment.startTime, end: segment.endTime ?? segment.startTime.map(end(after:))
            )
            space = ""
            // Some files name the speaker only at a change.
            let speaker = segment.speaker ?? runs.last?.speaker
            if let last = runs.last, last.speaker == speaker {
                runs[runs.count - 1].words.append(word)
            } else {
                runs.append((speaker, [word]))
            }
        }
        let words = runs.flatMap(\.words)
        let spaced = !cues && areSpaced(words)
        // No word joins over a change of speaker, also with no space segment there.
        let units = runs.flatMap { Self.units($0.words, spaced: spaced) }
        let speakers = Set(runs.map { cleaned($0.speaker ?? "") }).subtracting([""])
        return (units, cues, speakers.count)
    }

    private struct Whisper: Decodable {
        struct Word: Decodable {
            let word: String
            let start: Double?
            let end: Double?
        }
        struct Segment: Decodable {
            let start: Double?
            let end: Double?
            let text: String?
            let words: [Word]?
        }
        let segments: [Segment]?
        let words: [Word]?
    }

    /// The units, and true when a unit is a segment with no words.
    private static func whisper(_ data: Data) throws(TranscriptFileError) -> ([(Double?, Double?, String)], Bool) {
        guard let file = try? JSONDecoder().decode(Whisper.self, from: data) else { throw .unreadable }
        // The API gives segments with no words and the words at the top level: the words win.
        if let words = file.words, !words.isEmpty { return (units(words, spaced: areSpaced(words)), false) }
        let segments = file.segments ?? []
        let spaced = areSpaced(segments.flatMap { $0.words ?? [] })
        let units = segments.flatMap { segment in
            guard let words = segment.words, !words.isEmpty else {
                return [(segment.start, segment.end, segment.text ?? "")]
            }
            return Self.units(words, spaced: spaced)
        }
        return (units, segments.contains { ($0.words ?? []).isEmpty })
    }

    /// True for the words of Whisper, which writes a space before each new word. WhisperX and the API write none.
    private static func areSpaced(_ words: [Whisper.Word]) -> Bool {
        2 * words.count { $0.word.first?.isWhitespace == true } >= words.count
    }

    /// The units of the words of one segment. In `spaced` words, a word with no space before it is the rest of the word
    /// before it, as ".5" after " 3", but a word of a script that writes no spaces is not.
    private static func units(_ words: [Whisper.Word], spaced: Bool) -> [(Double?, Double?, String)] {
        var units: [(start: Double?, end: Double?, text: String)] = []
        for word in words {
            if spaced, let last = units.last, let end = last.text.last, let first = word.word.first,
                !first.isWhitespace, !(end.isUnspaced && first.isUnspaced)
            {
                // A rest with no time, or with a bad one, keeps the time of its word.
                let ends = [last.end, word.end].compactMap(\.self)
                units[units.count - 1] = (last.start ?? word.start, ends.max(), last.text + word.word)
            } else {
                units.append((word.start, word.end, word.word))
            }
        }
        return units
    }

    /// The cues of WebVTT or SRT in file order, with the lines of text of each.
    private struct CueLines {
        private(set) var cues: [(start: Double?, end: Double?, lines: [Substring])] = []
        private(set) var isOpen = false
        /// The index of the last cue, nil when it has none.
        private var index: Int?
        /// The number in the line before, nil when that line is not only digits.
        private var number: Int?

        /// Ends the text of the last cue.
        mutating func close() { (isOpen, number) = (false, nil) }

        /// Adds a line of text. With no open cue, it is a line before a timing line: an index or an identifier.
        mutating func add(_ line: Substring) {
            if isOpen { cues[cues.count - 1].lines.append(line) }
            let text = line.trimmingCharacters(in: .whitespaces)
            // `Int` also reads a sign.
            number = text.first?.isNumber == true ? Int(text) : nil
        }

        /// Starts a cue. With no blank line before it, its index is the last line of the open cue, and leaves it: a
        /// number that follows the index of that cue. Another number there is text, as a year.
        mutating func start(_ start: Double?, _ end: Double?) {
            if !isOpen {
                index = number
            } else if let number, number - 1 == index {
                cues[cues.count - 1].lines.removeLast()
                index = number
            } else {
                index = nil
            }
            cues.append((start, end, []))
            (isOpen, number) = (true, nil)
        }
    }

    /// The times on the two sides of the arrow in `line`, nil for a time that does not parse. Nil with no arrow.
    private static func arrowTimes(of line: Substring) -> (start: Double?, end: Double?, haveFraction: Bool)? {
        guard let arrow = line.firstRange(of: "-->") else { return nil }
        let start = line[..<arrow.lowerBound]
        let end = line[arrow.upperBound...].split(whereSeparator: \.isWhitespace).first ?? ""
        return (seconds(start), seconds(end), start.contains(".") || end.contains("."))
    }

    /// One unit per cue: the text lines joined, with each `<...>` tag removed and the character references read. The
    /// first line, and a NOTE, STYLE, or REGION block give none. The first line with an arrow in a block starts a cue,
    /// and a time there that does not parse gives a unit with no time. In the header, both times must parse.
    /// A later line with two times starts a cue too, but a range such as "10:00 --> 11:00" is text when the times of
    /// the cue have a fraction.
    private static func cues(_ text: String) -> [(Double?, Double?, String)] {
        let blocks = text.replacing("\r\n", with: "\n").replacing("\r", with: "\n").components(separatedBy: "\n\n")
        var reader = CueLines()
        for (index, block) in blocks.enumerated() {
            let isHeader = index == 0
            let lines = block.split(separator: "\n").dropFirst(isHeader ? 1 : 0)
            guard let first = lines.first, !isComment(first) else { continue }
            var haveFraction = false
            for line in lines {
                if let times = arrowTimes(of: line),
                    (!reader.isOpen && !isHeader) || (times.start != nil && times.end != nil),
                    times.haveFraction || !haveFraction
                {
                    reader.start(times.start, times.end)
                    haveFraction = times.haveFraction
                } else {
                    reader.add(line)
                }
            }
            reader.close()
        }
        return reader.cues.map { cue in
            (cue.start, cue.end, decoded(cue.lines.joined(separator: " ").replacing(/<[^>]*>/, with: "")))
        }
    }

    /// True for the first line of a block that is no cue: `NOTE` alone or before a space or a tab, and `STYLE` or
    /// `REGION` alone. An identifier such as `NOTES 1` or `STYLE 2` is none.
    private static func isComment(_ line: Substring) -> Bool {
        let word = line.prefix { $0 != " " && $0 != "\t" }
        return word == "NOTE"
            || ["STYLE", "REGION"].contains(word) && line[word.endIndex...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static let references = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "lrm": "\u{200E}",
        "rlm": "\u{200F}",
    ]

    /// The text with its character references read once, so `&amp;lt;` gives `&lt;`. An unknown name, a number of no
    /// character, and a reference with no semicolon stay.
    private static func decoded(_ text: String) -> String {
        text.replacing(/&(?:#([0-9]+)|#[xX]([0-9a-fA-F]+)|([a-z]+));/) { match in
            let read: String?
            if let name = match.3 {
                read = references[String(name)]
            } else {
                read = (match.1.flatMap { UInt32($0) } ?? match.2.flatMap { UInt32($0, radix: 16) }).flatMap(character)
            }
            return read ?? String(match.0)
        }
    }

    /// The character of a numeric reference. HTML reads 0x80 to 0x9F as Windows-1252.
    private static func character(_ number: UInt32) -> String? {
        if (0x80...0x9F).contains(number) { return String(bytes: [UInt8(number)], encoding: .windowsCP1252) }
        return Unicode.Scalar(number).map { String(Character($0)) }
    }

    /// One unit per cue: a timing line `hh:mm:ss,ttt --> hh:mm:ss,ttt`, then the text lines, to the
    /// next blank line. The index before a timing line is ignored, and so are the tags of
    /// the text: `<...>` and `{\...}`. A comma reads as a dot. No timing line is no SRT.
    private static func srt(_ text: String) throws(TranscriptFileError) -> [(Double?, Double?, String)] {
        var reader = CueLines()
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.allSatisfy(\.isWhitespace) {
                reader.close()
            } else if let times = arrowTimes(of: line.replacing(",", with: ".")) {
                reader.start(times.start, times.end)
            } else {
                reader.add(line)
            }
        }
        guard !reader.cues.isEmpty else { throw .unreadable }
        return reader.cues.map { cue in
            (cue.start, cue.end, cue.lines.joined(separator: " ").replacing(/<[^>]*>|\{\\[^}]*\}/, with: ""))
        }
    }

    /// `hh:mm:ss.ttt` or `mm:ss.ttt`, digits only: `Double` alone also reads a hex float.
    private static func seconds(_ text: Substring) -> Double? {
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)/),
            let hours = Double(match.1 ?? "0"), let minutes = Double(match.2), let seconds = Double(match.3)
        else { return nil }
        return hours * 3_600 + minutes * 60 + seconds
    }
}
