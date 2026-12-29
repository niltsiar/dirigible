/// The units of a transcript joined for a reader (decision 0061). The only init joins them, so a value always has
/// each unit once and in order. A phrase has the size that its author gave it: it is a subtitle of its own, with its
/// stored times. No subtitle of words ends after a later start.
struct ReadableSubtitles: Hashable, Sendable {
    /// The Podcast Namespace limit of an SRT line. Two lines and their break fill its 65-character WebVTT line.
    static let lineWidth = 32
    let subtitles: [Cue]
    private let sampleRate: Int

    /// `units` in start order, as `Session.units(ofTranscript:)` gives them.
    init(joining units: [Cue], sampleRate: Int) {
        var subtitles: [Cue] = []
        var laterStart: Frames?
        let joiner = Joiner(units: units, sampleRate: sampleRate)
        for group in joiner.groups().reversed() {
            let first = units[group.lowerBound]
            if let next = subtitles.last?.start, next > first.start { laterStart = next }
            var end = units[group].reduce(first.start) { max($0, $1.end) }
            if let laterStart, !joiner.staysAlone[group.lowerBound] { end = min(end, laterStart) }
            subtitles.append(Cue(start: first.start, end: end, text: joined(units[group].map(\.text))))
        }
        self.subtitles = subtitles.reversed()
        self.sampleRate = sampleRate
    }

    /// The subtitles joined into paragraphs, for a text file. A paragraph starts after a pause of 1.5 s, after a
    /// sentence at 600 characters, and after any subtitle at 1,200.
    var paragraphs: [Cue] {
        var paragraphs: [Cue] = []
        for subtitle in subtitles {
            guard let last = paragraphs.last else {
                paragraphs.append(subtitle)
                continue
            }
            let size = last.text.count
            if subtitle.start - last.end >= frames(1500, at: sampleRate) || size >= 1200
                || (size >= 600 && last.text.ends(withOneOf: sentenceMarks))
            {
                paragraphs.append(subtitle)
            } else {
                paragraphs[paragraphs.count - 1] = Cue(
                    start: last.start, end: max(last.end, subtitle.end), text: joined([last.text, subtitle.text]))
            }
        }
        return paragraphs
    }

    /// `text` in lines of at most `width` characters. A longer word has a line of its own, but a script that writes no
    /// spaces breaks inside it.
    static func lines(of text: String, width: Int) -> [String] {
        var lines: [String] = []
        for word in text.split(separator: " ") {
            let parts = parts(of: word, width: width)
            if let last = lines.last, last.count + 1 + parts[0].count <= width {
                lines[lines.count - 1] = "\(last) \(parts[0])"
            } else {
                lines.append(String(parts[0]))
            }
            lines += parts.dropFirst().map(String.init)
        }
        return lines
    }

    /// `text` in at most two lines. A cue has no word times to split at, so its lines get the smallest width over
    /// `width` that holds it.
    static func twoLines(of text: String, width: Int) -> [String] {
        var width = max(width, text.count / 2)
        while true {
            let lines = lines(of: text, width: width)
            if lines.count <= 2 { return lines }
            width += 1
        }
    }

    /// `word` cut at the last place in each `width` characters that has a character of an unspaced script beside it.
    private static func parts(of word: Substring, width: Int) -> [Substring] {
        var parts: [Substring] = []
        var rest = word
        while let edge = rest.index(rest.startIndex, offsetBy: width, limitedBy: rest.endIndex), edge < rest.endIndex {
            func canCut(_ place: Substring.Index) -> Bool {
                place > rest.startIndex && (rest[place].isUnspaced || rest[rest.index(before: place)].isUnspaced)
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
    private let sampleRate: Int
    /// The place of each unit in the joined text of all units, in characters.
    private let places: [Range<Int>]
    /// True for each phrase. When half of the units are phrases, they are the cues of a subtitle file, and a
    /// short cue such as "Yes." stays alone too.
    let staysAlone: [Bool]

    init(units: [Cue], sampleRate: Int) {
        self.units = units
        self.sampleRate = sampleRate
        var places: [Range<Int>] = []
        for (index, unit) in units.enumerated() {
            let space = index > 0 && needsSpace(units[index - 1].text, unit.text) ? 1 : 0
            let start = (places.last?.upperBound ?? 0) + space
            places.append(start..<(start + unit.text.count))
        }
        self.places = places
        let phrases = units.map(\.text.isPhrase)
        let areCues = 2 * phrases.count { $0 } >= phrases.count
        staysAlone = phrases.map { $0 || areCues }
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
        return next.start - end >= frames(700, at: sampleRate)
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
    fileprivate var isPhrase: Bool {
        split(separator: " ").count { $0.contains { $0.isLetter || $0.isNumber } } >= 2
            || count { $0.isUnspaced } > 8
    }

    fileprivate func ends(withOneOf marks: Set<Character>) -> Bool {
        guard let mark = last(where: { !closers.contains($0) }) else { return false }
        return marks.contains(mark)
    }
}

extension Character {
    /// A character of Thai, Lao, Burmese, Khmer, kana, or Han, or of their punctuation.
    fileprivate var isUnspaced: Bool {
        switch unicodeScalars.first!.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF,
            0xFF00...0xFFEF, 0x20000...0x323AF:
            true
        default: false
        }
    }
}
