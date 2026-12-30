/// The text of a correction (decision 0055, Correction). An empty value removes the words.
public struct CorrectedText: Hashable, Sendable {
    /// The parts of the text between white space.
    let parts: [String]
    public var isEmpty: Bool { parts.isEmpty }

    /// White space, a line break included, splits the parts. A character that the session cannot store throws
    /// `.invalidText`.
    public init(_ typed: String) throws(SessionError) {
        parts = typed.split(whereSeparator: \.isWhitespace).map(String.init)
        for part in parts { try Session.checkText(part) }
    }

    /// The words of `parts`. A part with no letter and no digit stays with the word before it, or with the word after
    /// it at the start.
    static func words(_ parts: some Sequence<String>) -> [[String]] {
        var words: [[String]] = []
        for part in parts {
            if let last = words.last, !part.hasLetterOrDigit || !last.contains(where: \.hasLetterOrDigit) {
                words[words.count - 1].append(part)
            } else {
                words.append([part])
            }
        }
        return words
    }
}

/// The correction of transcript words (decision 0055, Correction).
extension Session {
    /// The largest count of the words of one call.
    package static let correctionLimit = 500

    /// A word of a unit: the index of the unit in the call, and its parts between white space.
    private typealias UnitWord = (unit: Int, parts: [String])

    /// Corrects the text of `occurrences` to `text`, and returns the words that show in their place, in timeline order.
    /// The words that are equal at the two ends stay as they are, and the words between them are the one place that
    /// changes. Each word keeps its number and its range. The same text changes nothing. Each throw changes nothing:
    /// `.unknownWord` for an occurrence that is not shown now, `.wordsNotTogether`, `.correctionCrossesBorder`, and
    /// `.noRoomForWords` for another count of words.
    @discardableResult
    mutating func correctWords(_ occurrences: [WordOccurrence], to text: CorrectedText)
        throws(SessionError) -> [SpokenWord]
    {
        let (track, clips, units) = try wordsTogether(occurrences)
        let transcript = units[0].occurrence.word.transcript
        let old = units.indices.flatMap { unit -> [UnitWord] in
            let words = CorrectedText.words(units[unit].text.split(separator: " ").map(String.init))
            // A text of only spaces is a word too, so each place has a word.
            return (words.isEmpty ? [[]] : words).map { (unit, $0) }
        }
        guard let place = Self.place(in: old, of: text.parts) else { return units }
        let touched = units[old[place.old.lowerBound].unit...old[place.old.upperBound - 1].unit]
        let typed = CorrectedText.words(place.typed)
        let shown = Set(units.map(\.occurrence))

        var words = old.map(\.parts)
        guard typed.count == place.old.count else { throw .noRoomForWords }
        words.replaceSubrange(place.old, with: typed)

        var parts = [[String]](repeating: [], count: units.count)
        for (word, new) in zip(old, words) { parts[word.unit] += new }
        var texts: [Int: String] = [:]
        for unit in touched.indices {
            let (number, text) = (units[unit].occurrence.word.number, parts[unit].joined(separator: " "))
            // Two clips of the same audio show one word, and it has one text.
            guard texts[number] == nil || texts[number] == text else { throw .correctionCrossesBorder }
            texts[number] = text
        }
        setTexts(texts, in: transcript)
        return shownWords(on: track, clips: clips).filter { shown.contains($0.occurrence) }
    }

    /// The words of `occurrences` in timeline order, with their track and the range of its clips from the first named
    /// clip to the last one. The words of their transcript in these clips decide what is next to what.
    private func wordsTogether(_ occurrences: [WordOccurrence])
        throws(SessionError) -> (track: Track, clips: Range<Int>, units: [SpokenWord])
    {
        let ids = Set(occurrences.map(\.clip))
        let lanes = tracks.compactMap { track -> (track: Track, clips: Range<Int>, words: [SpokenWord])? in
            guard let first = track.clips.firstIndex(where: { ids.contains($0.id) }),
                let last = track.clips.lastIndex(where: { ids.contains($0.id) })
            else { return nil }
            return (track, first..<(last + 1), shownWords(on: track, clips: first..<(last + 1)))
        }
        let present = Set(lanes.flatMap { $0.words.map(\.occurrence) })
        if let missing = occurrences.first(where: { !present.contains($0) }) { throw .unknownWord(missing) }
        let named = Set(occurrences)
        guard lanes.count == 1, named.count <= Self.correctionLimit, Set(named.map(\.word.transcript)).count == 1
        else { throw .wordsNotTogether }
        let words = lanes[0].words.filter { $0.occurrence.word.transcript == occurrences[0].word.transcript }
        let first = words.firstIndex { named.contains($0.occurrence) }!
        let units = Array(words[first...].prefix(named.count))
        guard units.allSatisfy({ named.contains($0.occurrence) }) else { throw .wordsNotTogether }
        return (lanes[0].track, lanes[0].clips, units)
    }

    /// The part of `old` that changes, and its new parts: all but the words that are equal at the two ends. New parts
    /// with no old word take the word before them, or the word after them at the start. Nil when nothing changes.
    private static func place(in old: [UnitWord], of new: [String]) -> (old: Range<Int>, typed: ArraySlice<String>)? {
        var (first, end) = (0, old.count)
        var typed = new[...]
        while first < end, typed.starts(with: old[first].parts) {
            typed = typed.dropFirst(old[first].parts.count)
            first += 1
        }
        while first < end, typed.suffix(old[end - 1].parts.count).elementsEqual(old[end - 1].parts) {
            typed = typed.dropLast(old[end - 1].parts.count)
            end -= 1
        }
        guard first < end || !typed.isEmpty else { return nil }
        if first == end, first > 0 {
            first -= 1
            typed = new[(typed.startIndex - old[first].parts.count)..<typed.endIndex]
        } else if first == end {
            typed = new[typed.startIndex..<(typed.endIndex + old[end].parts.count)]
            end += 1
        }
        return (first..<end, typed)
    }

    /// Gives each word of `transcript` with a number of `texts` its new text, in each file.
    private mutating func setTexts(_ texts: [Int: String], in transcript: TranscriptID) {
        for (file, anchors) in transcripts[transcript]?.words ?? [:]
        where anchors.all.contains(where: { texts[$0.number] != nil }) {
            let kept = anchors.all.map { anchor in
                Anchor(number: anchor.number, range: anchor.range, text: texts[anchor.number] ?? anchor.text)
            }
            setWords(kept, file: file, transcript: transcript)
        }
    }
}
