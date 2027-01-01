/// One place of a phrase on the timeline, and the text that a correction of all places gives it (decision 0055, All
/// places).
public struct CorrectionPlace: Hashable, Sendable, Identifiable {
    /// The same after an edit that keeps the words, the clip, and the two texts, also when the clip moves.
    public struct ID: Hashable, Sendable {
        package let occurrences: [WordOccurrence]
        /// The parts of the place in the joined texts of its words, split at white space.
        package let parts: Range<Int>
        package let text: String
        package let newText: String
    }

    public let id: ID
    /// The words of the transcript that hold the place. A cue can hold more than the place.
    package let words: [SpokenWord]
    package let track: TrackID
    /// The timeline range of `words`.
    package let range: Range<Frames>

    package var parts: Range<Int> { id.parts }
    package var text: String { id.text }
    package var newText: String { id.newText }
}

extension Session {
    /// The places of `phrase` that `text` changes, on all tracks, in timeline order. A place is a run of whole words on
    /// one track: case does not count, accents count, and at the edges of a word only the marks of a sentence do not
    /// count. A word under two clips gives its places at the first one. A phrase with no letter and no digit has none.
    func places(of phrase: String, to text: CorrectedText) -> [CorrectionPlace] {
        guard phrase.hasLetterOrDigit else { return [] }
        let rule = PlaceRule(old: phrase, new: text)
        let found = tracks.enumerated().flatMap { lane, track in
            rule.places(in: shownWords(on: track)).map { (place: $0, lane: lane) }
        }.sorted {
            ($0.place.range.lowerBound, $0.place.words[0].occurrence.word, $0.lane, $0.place.parts.lowerBound)
                < ($1.place.range.lowerBound, $1.place.words[0].occurrence.word, $1.lane, $1.place.parts.lowerBound)
        }
        var shown: [WordID: WordOccurrence] = [:]
        return found.map(\.place).filter { place in
            let occurrences = place.id.occurrences
            guard occurrences.allSatisfy({ shown[$0.word, default: $0] == $0 }) else { return false }
            for occurrence in occurrences { shown[occurrence.word] = occurrence }
            return true
        }
    }
}

/// The words of a text. A part with only marks goes with the word before it, or with the word after it at the start.
private struct PlaceWords {
    private(set) var parts: [String] = []
    /// The parts of each word.
    private(set) var ranges: [Range<Int>] = []
    /// What a match compares: each word with no case and no mark of a sentence at its edges.
    private(set) var tokens: [String] = []

    init(_ texts: some Sequence<String>) {
        for part in texts {
            let token = WordEdges(part).word.lowercased()
            if let last = tokens.last, token.isEmpty || last.isEmpty {
                ranges[ranges.count - 1] = ranges[ranges.count - 1].lowerBound..<(parts.count + 1)
                if last.isEmpty { tokens[tokens.count - 1] = token }
            } else {
                ranges.append(parts.count..<(parts.count + 1))
                tokens.append(token)
            }
            parts.append(part)
        }
    }

    func texts(_ words: Range<Int>) -> [String] { ranges[words].map { parts[$0].joined(separator: " ") } }
}

/// A text as the marks of a sentence before it, the word, and the marks after it. Each other mark, such as "#", "&",
/// or "%", is a part of the word, and so is one period at the start (".NET").
private struct WordEdges {
    let lead: String
    let word: String
    let trail: String

    init(_ text: String) {
        var rest = text[...]
        while let first = rest.first, first.isSentenceMark {
            let periods = rest.prefix { $0 == "." }.count
            if periods == 1, let next = rest.dropFirst().first, !next.isSentenceMark { break }
            rest = rest.dropFirst(max(periods, 1))
        }
        lead = String(text[..<rest.startIndex])
        while let last = rest.last, last.isSentenceMark { rest = rest.dropLast() }
        word = String(rest)
        trail = String(text[rest.endIndex...])
    }
}

extension Character {
    /// White space, or a mark at the edge of a word that the match ignores. `Session.searchWords` ignores each of them
    /// too, so `words(matching:)` lists each word of a place.
    fileprivate var isSentenceMark: Bool {
        if isASCII { return isWhitespace || ",.:;?!\"'()[]{}-".contains(self) }
        if "\u{BF}\u{A1}\u{2026}".contains(self) || isWhitespace { return true }
        // Full width, ideographic, Arabic, and the danda.
        if "\u{FF01}\u{FF02}\u{FF07}\u{FF0C}\u{FF0E}\u{FF1A}\u{FF1B}\u{FF1F}".contains(self)
            || "\u{3001}\u{3002}\u{FF61}\u{FF64}".contains(self)
            || "\u{60C}\u{61B}\u{61F}\u{6D4}\u{964}\u{965}".contains(self)
        {
            return true
        }
        return switch unicodeScalars.first?.properties.generalCategory {
        case .initialPunctuation, .finalPunctuation, .openPunctuation, .closePunctuation, .dashPunctuation: true
        default: false
        }
    }

    fileprivate var isQuote: Bool {
        let category = unicodeScalars.first?.properties.generalCategory
        return "\"'\u{FF02}\u{FF07}".contains(self) || category == .initialPunctuation || category == .finalPunctuation
    }
}

/// The match of an old phrase, and the text that a new phrase gives each place.
private struct PlaceRule {
    private let old: [String]
    private let oldTokens: [String]
    private let new: [String]
    private let newTokens: [String]
    /// The words of a place that change: all but the words that are equal at the two ends.
    private let changed: Range<Int>
    /// The new words in their place.
    private let middle: [String]

    /// `phrase` has a letter or a digit.
    init(old phrase: String, new text: CorrectedText) {
        let (old, new) = (
            PlaceWords(phrase.split(whereSeparator: \.isWhitespace).map(String.init)), PlaceWords(text.parts)
        )
        (self.old, self.new) = (old.texts(old.ranges.indices), new.texts(new.ranges.indices))
        (oldTokens, newTokens) = (old.tokens, new.tokens)

        var (first, end, newEnd) = (0, self.old.count, self.new.count)
        while first < end, first < newEnd, self.old[first] == self.new[first] { first += 1 }
        while end > first, newEnd > first, self.old[end - 1] == self.new[newEnd - 1] {
            (end, newEnd) = (end - 1, newEnd - 1)
        }
        // Only added or only removed words take the word beside them, so the place keeps the marks at its edge.
        if !self.new.isEmpty, (first == end) != (first == newEnd) {
            if first > 0 { first -= 1 } else { (end, newEnd) = (end + 1, newEnd + 1) }
        }
        (changed, middle) = (first..<end, Array(self.new[first..<newEnd]))
    }

    /// The places in `units`, the shown words of one track, from left to right. A place with an equal result is none.
    func places(in units: [SpokenWord]) -> [CorrectionPlace] {
        var origins: [(unit: Int, part: Int)] = []
        var parts: [String] = []
        for (unit, word) in units.enumerated() {
            for (part, text) in word.text.split(whereSeparator: \.isWhitespace).enumerated() {
                origins.append((unit, part))
                parts.append(String(text))
            }
        }
        let lane = PlaceWords(parts)
        var places: [CorrectionPlace] = []
        var word = 0
        while word + old.count <= lane.tokens.count {
            let match = word..<(word + old.count)
            guard lane.tokens[match].elementsEqual(oldTokens) else {
                word += 1
                continue
            }
            word = match.upperBound
            let texts = lane.texts(match)
            let (text, newText) = (texts.joined(separator: " "), corrected(texts))
            guard text != newText, !standsInNew(match, of: lane.tokens) else { continue }
            let held = lane.ranges[match.lowerBound].lowerBound..<lane.ranges[match.upperBound - 1].upperBound
            let (first, last) = (origins[held.lowerBound], origins[held.upperBound - 1])
            let words = Array(units[first.unit...last.unit])
            places.append(
                CorrectionPlace(
                    id: CorrectionPlace.ID(
                        occurrences: words.map(\.occurrence), parts: first.part..<(first.part + held.count), text: text,
                        newText: newText),
                    words: words, track: words[0].track,
                    range: words[0].range.lowerBound..<words.map(\.range.upperBound).max()!))
        }
        return places
    }

    /// True when the whole new phrase already stands around the place, as "Claude Code" around "Claude".
    private func standsInNew(_ match: Range<Int>, of tokens: [String]) -> Bool {
        guard new.count > old.count else { return false }
        return (0...(new.count - old.count)).contains { offset in
            let start = match.lowerBound - offset
            return start >= 0 && start + new.count <= tokens.count
                && newTokens[offset...].starts(with: oldTokens)
                && tokens[start..<(start + new.count)].elementsEqual(newTokens)
        }
    }

    /// The text of a place with the words `texts`.
    private func corrected(_ texts: [String]) -> String {
        let middle = styled(texts[changed].joined(separator: " "))
        return (texts[..<changed.lowerBound] + (middle.isEmpty ? [] : [middle]) + texts[changed.upperBound...])
            .joined(separator: " ")
    }

    /// The new words with the marks at the edges of `place`, and with its capital.
    private func styled(_ place: String) -> String {
        let (typed, before) = (middle.joined(separator: " "), old[changed].joined(separator: " "))
        guard place != before, !typed.isEmpty else { return typed }
        let (had, has, at) = (WordEdges(before), WordEdges(typed), WordEdges(place))
        // The marks that only the new text has are a part of the name.
        let lead = has.lead.hasPrefix(had.lead) ? String(has.lead.dropFirst(had.lead.count)) : ""
        let trail = has.trail.hasSuffix(had.trail) ? String(has.trail.dropLast(had.trail.count)) : ""
        var start = at.lead.holds(marks: lead) ? at.lead : at.lead + lead
        let end = at.trail.holds(marks: trail) ? at.trail : trail + at.trail
        var word = has.word
        let firstWord = word.prefix { !$0.isWhitespace }
        if at.word.first?.isUppercase == true, had.word.first?.isLowercase == true,
            firstWord.contains(where: \.isLowercase), !firstWord.contains(where: \.isUppercase)
        {
            word = word.prefix(1).uppercased() + word.dropFirst()
        }
        // The periods of an ellipsis would hide the period of ".NET".
        if word.hasPrefix("."), start.hasSuffix(".") {
            while start.hasSuffix(".") { start.removeLast() }
            start += "\u{2026}"
        }
        let result = start + word + end
        return result == before ? typed : result
    }
}

extension String {
    /// True when the text has `marks`, with all kinds of quotes as one mark.
    fileprivate func holds(marks: String) -> Bool {
        func plain(_ text: String) -> String { String(text.map { $0.isQuote ? "\"" : $0 }) }
        return marks.isEmpty || plain(self).contains(plain(marks))
    }
}
