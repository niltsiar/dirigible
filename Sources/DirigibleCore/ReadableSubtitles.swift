/// The units of one voice joined for a reader (decision 0061). The only init joins them, so a value always has
/// each unit once and in order. A phrase has the size that its author gave it: it is a subtitle of its own, with its
/// stored times. No subtitle of words ends after a later start.
struct ReadableSubtitles: Hashable, Sendable {
    /// The Podcast Namespace limit of an SRT line. Two lines and their break fill its 65-character WebVTT line.
    static let lineWidth = 32
    let subtitles: [Cue]

    /// `units` in start order. `staysAlone` has one value for each unit: true for a subtitle of its own.
    init(joining units: [Cue], staysAlone: [Bool], sampleRate: Int) {
        var subtitles: [Cue] = []
        var laterStart: Frames?
        let joiner = Joiner(units: units, staysAlone: staysAlone, sampleRate: sampleRate)
        for group in joiner.groups().reversed() {
            let first = units[group.lowerBound]
            if let next = subtitles.last?.start, next > first.start { laterStart = next }
            var end = units[group].reduce(first.start) { max($0, $1.end) }
            if let laterStart, !staysAlone[group.lowerBound] { end = min(end, laterStart) }
            subtitles.append(Cue(start: first.start, end: end, text: joined(units[group].map(\.text))))
        }
        self.subtitles = subtitles.reversed()
    }

    /// `text` in lines of at most `width` characters. A longer word has a line of its own, but a script that writes no
    /// spaces breaks inside it. A trailing mark stays on the line of the word before it. The first line has the whole
    /// `prefix` and the start of the text, whatever its size is.
    static func lines(of text: String, width: Int, prefix: String = "") -> [String] {
        var words: [String] = []
        for word in text.split(separator: " ") {
            if word.isTrailingMark, let last = words.indices.last {
                words[last] += " \(word)"
            } else {
                words.append(String(word))
            }
        }
        var lines: [String] = []
        for word in words {
            let parts = parts(of: word[...], first: lines.isEmpty ? max(1, width - prefix.count) : width, width: width)
            if let last = lines.last, last.count + 1 + parts[0].count <= width {
                lines[lines.count - 1] = "\(last) \(parts[0])"
            } else {
                lines.append(lines.isEmpty ? "\(prefix)\(parts[0])" : String(parts[0]))
            }
            lines += parts.dropFirst().map(String.init)
        }
        return lines
    }

    /// `prefix` and `text` in at most two lines. A cue has no word times to split at, so its lines get the smallest
    /// width over `width` that holds it.
    static func twoLines(of text: String, width: Int, prefix: String = "") -> [String] {
        var width = max(width, (prefix.count + text.count) / 2)
        while true {
            let lines = lines(of: text, width: width, prefix: prefix)
            if lines.count <= 2 { return lines }
            width += 1
        }
    }

    /// `word` cut at the last place in each `width` characters that has a character of an unspaced script beside it,
    /// but not before a space. The first part has the room `first`.
    private static func parts(of word: Substring, first: Int, width: Int) -> [Substring] {
        var parts: [Substring] = []
        var rest = word
        while let edge = rest.index(
            rest.startIndex, offsetBy: parts.isEmpty ? first : width, limitedBy: rest.endIndex), edge < rest.endIndex
        {
            func canCut(_ place: Substring.Index) -> Bool {
                place > rest.startIndex && rest[place] != " "
                    && (rest[place].isUnspaced || rest[rest.index(before: place)].isUnspaced)
            }
            guard let cut = rest[...edge].indices.last(where: canCut) ?? rest[edge...].indices.first(where: canCut)
            else { break }
            parts.append(rest[..<cut])
            rest = rest[cut...]
        }
        return parts + [rest]
    }
}

/// Finds the units that each subtitle joins.
private struct Joiner {
    private let units: [Cue]
    private let staysAlone: [Bool]
    private let sampleRate: Int
    /// The place of each unit in the joined text of all units, in characters.
    private let places: [Range<Int>]

    init(units: [Cue], staysAlone: [Bool], sampleRate: Int) {
        self.units = units
        self.staysAlone = staysAlone
        self.sampleRate = sampleRate
        var places: [Range<Int>] = []
        for (index, unit) in units.enumerated() {
            let space = index > 0 && needsSpace(units[index - 1].text, unit.text) ? 1 : 0
            let start = (places.last?.upperBound ?? 0) + space
            places.append(start..<(start + unit.text.count))
        }
        self.places = places
    }

    func groups() -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var (first, end) = (0, Frames.zero)
        for index in units.indices {
            if index > first, isEnd(before: index, first: first, end: end) {
                groups += split(first..<index)
                (first, end) = (index, .zero)
            }
            end = max(end, units[index].end)
        }
        return units.isEmpty ? [] : groups + split(first..<units.count)
    }

    /// True when the group from `first`, with the largest end `end`, stops before unit `index`.
    private func isEnd(before index: Int, first: Int, end: Frames) -> Bool {
        let (last, next) = (units[index - 1], units[index])
        if staysAlone[index - 1] || staysAlone[index] { return true }
        guard startsLater(index) else { return false }
        return TextLimits.isShortPause(next.start - end, sampleRate: sampleRate)
            || (last.text.ends(withOneOf: sentenceMarks)
                && next.start - units[first].start >= frames(1000, at: sampleRate))
    }

    /// A subtitle that ends before unit `index` has a length of 1 ms or more, the unit of a subtitle file.
    private func startsLater(_ index: Int) -> Bool {
        units[index].start - units[index - 1].start >= frames(1, at: sampleRate)
    }

    /// `group` in parts that fit, each cut near the middle: after a clause mark in the middle half, else at any word.
    private func split(_ group: Range<Int>) -> [Range<Int>] {
        guard !fits(group) else { return [group] }
        let text = characters(of: group)
        /// The difference of the sizes of the two parts.
        func distance(_ place: Int) -> Int {
            abs((places[place - 1].upperBound - text.lowerBound) - (text.upperBound - places[place].lowerBound))
        }
        let cuts = group.dropFirst().filter(startsLater)
        let clauses = cuts.filter { 2 * distance($0) <= text.count && units[$0 - 1].text.ends(withOneOf: clauseMarks) }
        guard let cut = (clauses.isEmpty ? cuts : clauses).min(by: { distance($0) < distance($1) }) else {
            return [group]
        }
        return split(group.lowerBound..<cut) + split(cut..<group.upperBound)
    }

    private func characters(of group: Range<Int>) -> Range<Int> {
        places[group.lowerBound].lowerBound..<places[group.upperBound - 1].upperBound
    }

    /// Two lines, and 7 s, the longest time of the Netflix general rules.
    private func fits(_ group: Range<Int>) -> Bool {
        let units = units[group]
        let start = self.units[group.lowerBound].start
        let end = units.reduce(start) { max($0, $1.end) }
        // The count comes first: without it, each cut of a long group makes its whole text again.
        guard characters(of: group).count <= 2 * ReadableSubtitles.lineWidth + 1,
            end - start <= frames(7000, at: sampleRate)
        else {
            return false
        }
        let lines = ReadableSubtitles.lines(of: joined(units.map(\.text)), width: ReadableSubtitles.lineWidth)
        return lines.count <= 2 && lines.allSatisfy { $0.count <= ReadableSubtitles.lineWidth }
    }
}

/// `milliseconds` in whole frames, rounded up.
private func frames(_ milliseconds: Int, at sampleRate: Int) -> Frames {
    Frames((milliseconds * sampleRate + 999) / 1000)
}

/// A space goes between two texts, but not between two characters of a script that writes none.
private func needsSpace(_ last: String, _ next: String) -> Bool {
    guard let last = last.last, let first = next.first else { return false }
    return !(last.isUnspaced && first.isUnspaced)
}

private func joined(_ texts: [String]) -> String {
    var text = ""
    for next in texts {
        if needsSpace(text, next) { text += " " }
        text += next
    }
    return text
}

/// With the ellipsis, the ideographic and full-width marks, the Arabic question mark and full stop, and the danda.
private let sentenceMarks: Set<Character> = [
    ".", "?", "!", "\u{2026}", "\u{3002}", "\u{FF1F}", "\u{FF01}", "\u{061F}", "\u{06D4}", "\u{0964}",
]
/// With the ideographic, full-width, and Arabic commas.
private let clauseMarks: Set<Character> = [",", ";", ":", "\u{3001}", "\u{FF0C}", "\u{060C}"]
/// The closing quotes and brackets that can follow a mark. German closes with U+201C and U+00AB.
private let closers: Set<Character> = [
    "\"", "'", ")", "]", "\u{201D}", "\u{2019}", "\u{201C}", "\u{AB}", "\u{BB}", "\u{300D}", "\u{300F}",
]

extension String {
    /// True for a text of several words. Whisper writes "- very" and "10 %" as one word, so a part with no letter
    /// and no digit does not count. A word unit of an unspaced script has 1 to 4 characters, and few katakana words
    /// have more than 8.
    package var isPhrase: Bool {
        split(separator: " ").count(where: \.hasLetterOrDigit) >= 2 || count { $0.isUnspaced } > 8
    }

    fileprivate func ends(withOneOf marks: Set<Character>) -> Bool {
        guard let mark = last(where: { !closers.contains($0) }) else { return false }
        return marks.contains(mark)
    }
}

extension StringProtocol {
    package var hasLetterOrDigit: Bool { contains { $0.isLetter || $0.isNumber } }

    /// True for a text with no letter and no digit that starts with a mark of the word before it. French writes a
    /// space between the two: "soir ?".
    package var isTrailingMark: Bool { "?!:;%&".contains(first ?? " ") && !hasLetterOrDigit }
}

extension Character {
    /// A character of Thai, Lao, Burmese, Khmer, kana, or Han, or of their punctuation.
    var isUnspaced: Bool {
        switch unicodeScalars.first!.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF,
            0xFF00...0xFFEF, 0x20000...0x323AF:
            true
        default: false
        }
    }
}

/// The name of a track as a speaker: one line with single spaces and no colon, and never empty.
struct SpeakerName: Hashable, Sendable {
    let text: String

    init?(track name: String) {
        let parts = name.split { $0.isWhitespace || $0 == ":" }
        guard !parts.isEmpty else { return nil }
        text = parts.joined(separator: " ")
    }
}

/// The track that words show on. They join in timeline order, from each transcript, and never with those of another
/// voice.
struct Voice: Hashable, Sendable {
    /// Nil when the export is of one transcript with no names: its words are one group, also on two tracks. The
    /// choice decides this and mute does not: an export of all that mute leaves with one transcript keeps the tracks.
    let track: TrackID?
    /// Nil with names off, and for a track with no name to write.
    let speaker: SpeakerName?
}

/// A shown unit of a transcript, and its voice.
struct SpokenUnit: Hashable, Sendable {
    let transcript: TranscriptID
    let voice: Voice
    let cue: Cue
}

/// The subtitles of all voices in start order (decision 0061). Each voice is joined alone, so people who talk at the
/// same time keep their own subtitles, and their times overlap.
struct SpeakerSubtitles: Hashable, Sendable {
    struct Subtitle: Hashable, Sendable {
        let voice: Voice
        let cue: Cue
    }

    /// At one start, the voice that speaks first in the file comes first.
    let subtitles: [Subtitle]
    private let sampleRate: Int

    /// `units` in start order, as `Session.units(ofTranscript:)` gives them. With `eachWord`, each unit is a subtitle.
    init(joining units: [SpokenUnit], eachWord: Bool, sampleRate: Int) {
        let staysAlone = Self.staysAlone(units)
        let voices = Dictionary(grouping: units.indices) { units[$0].voice }.values.sorted { $0[0] < $1[0] }
        let grouped = voices.flatMap { (own: [Int]) -> [Subtitle] in
            let (cues, alone) = (own.map { units[$0].cue }, own.map { staysAlone[$0] })
            let shown =
                eachWord
                ? cues : ReadableSubtitles(joining: cues, staysAlone: alone, sampleRate: sampleRate).subtitles
            return shown.map { Subtitle(voice: units[own[0]].voice, cue: $0) }
        }
        subtitles = grouped.enumerated().sorted {
            ($0.element.cue.start, $0.offset) < ($1.element.cue.start, $1.offset)
        }.map(\.element)
        self.sampleRate = sampleRate
    }

    /// True for each phrase and each cue.
    private static func staysAlone(_ units: [SpokenUnit]) -> [Bool] {
        let phrases = units.map(\.cue.text.isPhrase)
        let cues = Dictionary(grouping: zip(units, phrases), by: \.0.transcript).mapValues { areCues($0.map(\.1)) }
        return zip(units, phrases).map { $1 || cues[$0.transcript]! }
    }

    /// `isPhrase` has one value for each unit of a transcript. When half of the units are phrases, all units are the
    /// cues of a subtitle file, also a short one such as "Yes.".
    static func areCues(_ isPhrase: [Bool]) -> Bool { 2 * isPhrase.count { $0 } >= isPhrase.count }

    /// The subtitles joined into paragraphs, for a text file. A paragraph starts with a new voice, after a pause of
    /// 1.5 s, after a sentence at 600 characters, and after any subtitle at 1,200.
    var paragraphs: [Subtitle] {
        var paragraphs: [Subtitle] = []
        for subtitle in inWholeSentences {
            guard let last = paragraphs.last, last.voice == subtitle.voice,
                !last.cue.stops(before: subtitle.cue, at: .paragraph, sampleRate: sampleRate)
            else {
                paragraphs.append(subtitle)
                continue
            }
            paragraphs[paragraphs.count - 1] = Subtitle(voice: last.voice, cue: last.cue.adding(subtitle.cue))
        }
        return paragraphs
    }

    /// The subtitles with each sentence whole, in the order of the sentence starts. A sentence of a voice ends after an
    /// end mark, before a pause of 1.5 s, or at 300 characters.
    private var inWholeSentences: [Subtitle] {
        var sentences: [(whole: Cue, subtitles: [Subtitle])] = []
        /// The place of the last sentence of each voice.
        var last: [Voice: Int] = [:]
        for subtitle in subtitles {
            if let index = last[subtitle.voice],
                !sentences[index].whole.stops(before: subtitle.cue, at: .sentence, sampleRate: sampleRate)
            {
                sentences[index].whole = sentences[index].whole.adding(subtitle.cue)
                sentences[index].subtitles.append(subtitle)
            } else {
                last[subtitle.voice] = sentences.count
                sentences.append((subtitle.cue, [subtitle]))
            }
        }
        return sentences.flatMap { $0.subtitles }
    }

    /// The text file: the paragraphs, with the name at each change of speaker.
    var text: String {
        var last: SpeakerName?
        let texts = paragraphs.map { paragraph -> String in
            defer { last = paragraph.voice.speaker }
            guard let speaker = paragraph.voice.speaker, speaker != last else { return paragraph.cue.text }
            return "\(speaker.text): \(paragraph.cue.text)"
        }
        return texts.joined(separator: "\n\n") + "\n"
    }
}

/// The sizes at which a joined text ends, in characters.
package struct TextLimits: Sendable {
    /// After a sentence.
    let sentence: Int
    /// After any text.
    let longest: Int
    /// The paragraphs of the text file and of the transcript pane.
    package static let paragraph = TextLimits(sentence: 600, longest: 1200)
    /// The sentences of the text file and of the transcript pane.
    package static let sentence = TextLimits(sentence: 0, longest: 300)

    /// A pause that ends a subtitle.
    package static func isShortPause(_ gap: Frames, sampleRate: Int) -> Bool { gap >= frames(700, at: sampleRate) }

    /// A pause that ends the speech of a voice.
    package static func isPause(_ gap: Frames, sampleRate: Int) -> Bool { gap >= frames(1500, at: sampleRate) }

    /// True when a joined text of `size` characters that ends with `last` stops before a next part that comes `gap`
    /// after it: at a pause of 1.5 s, or at one of the sizes.
    package func stops(after last: String, size: Int, gap: Frames, sampleRate: Int) -> Bool {
        Self.isPause(gap, sampleRate: sampleRate) || size >= longest
            || (size >= sentence && last.ends(withOneOf: sentenceMarks))
    }
}

extension Cue {
    /// True when a joined text ends before `next`.
    fileprivate func stops(before next: Cue, at limits: TextLimits, sampleRate: Int) -> Bool {
        limits.stops(after: text, size: text.count, gap: next.start - end, sampleRate: sampleRate)
    }

    /// This cue and `next` as one.
    fileprivate func adding(_ next: Cue) -> Cue {
        Cue(start: start, end: max(end, next.end), text: joined([text, next.text]))
    }
}
