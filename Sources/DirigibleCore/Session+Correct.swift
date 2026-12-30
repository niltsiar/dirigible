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
    /// The largest count of the words of one call, and of the new words that share a time.
    package static let correctionLimit = 500

    /// A word of a unit: the index of the unit in the call, and its parts between white space.
    private typealias UnitWord = (unit: Int, parts: [String])

    /// The texts of `occurrences` on `track`, or nil when one of them does not show.
    package func texts(of occurrences: [WordOccurrence], on track: TrackID) -> [String]? {
        guard let track = tracks.first(where: { $0.id == track }) else { return nil }
        let words = Dictionary(
            shownWords(on: track, only: Set(occurrences)).map { ($0.occurrence, $0.text) },
            uniquingKeysWith: { first, _ in first })
        let texts = occurrences.compactMap { words[$0] }
        return texts.count == occurrences.count ? texts : nil
    }

    /// Corrects the text of `occurrences` to `text`, and returns the words that show in their place, in timeline order.
    /// The words that are equal at the two ends stay as they are, and the words between them are the one place that
    /// changes. With the same count of words, each word keeps its number and its range. No new word removes the words,
    /// and the audio stays. With another count, the new words share the time of the old ones (`share`), but a cue
    /// stays one unit. The same text changes nothing. Each throw changes nothing: `.unknownWord` for an occurrence that
    /// is not shown now, `.wordsNotTogether`, `.correctionCrossesBorder`, and `.noRoomForWords`.
    @discardableResult
    public mutating func correctWords(_ occurrences: [WordOccurrence], to text: CorrectedText)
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
        // Two clips of the same audio show one word, and it has one text.
        let kept = Set((units[..<touched.startIndex] + units[touched.endIndex...]).map(\.occurrence.word.number))
        guard kept.isDisjoint(with: touched.map(\.occurrence.word.number)) else { throw .correctionCrossesBorder }
        let typed = CorrectedText.words(place.typed)
        var shown = Set(units.map(\.occurrence))

        var words = old.map(\.parts)
        if typed.count == place.old.count {
            words.replaceSubrange(place.old, with: typed)
        } else if typed.isEmpty {
            for index in place.old { words[index] = [] }
        } else if isCue(touched, in: transcript) {
            guard touched.count == 1 else { throw .correctionCrossesBorder }
            for index in place.old { words[index] = [] }
            words[place.old.lowerBound] = Array(place.typed)
        } else {
            shown.subtract(touched.map(\.occurrence))
            shown.formUnion(try share(touched, among: typed.map { $0.joined(separator: " ") }))
            return shownWords(on: track, clips: clips, only: shown)
        }

        var parts = [[String]](repeating: [], count: units.count)
        for (word, new) in zip(old, words) { parts[word.unit] += new }
        var texts: [Int: String] = [:]
        for unit in touched.indices {
            let (number, text) = (units[unit].occurrence.word.number, parts[unit].joined(separator: " "))
            guard texts[number] == nil || texts[number] == text else { throw .correctionCrossesBorder }
            texts[number] = text
        }
        setTexts(texts, in: transcript)
        return shownWords(on: track, clips: clips, only: shown)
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
        let named = Set(occurrences)
        let present = Set(lanes.flatMap { $0.words.lazy.map(\.occurrence).filter(named.contains) })
        if let missing = occurrences.first(where: { !present.contains($0) }) { throw .unknownWord(missing) }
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

    /// True for a unit of a subtitle file: a phrase, or a unit of a transcript of cues.
    private func isCue(_ units: ArraySlice<SpokenWord>, in transcript: TranscriptID) -> Bool {
        if units.contains(where: \.text.isPhrase) { return true }
        let all = (transcripts[transcript]?.words ?? [:]).values.flatMap(\.all)
        return SpeakerSubtitles.areCues(all.map(\.text.isPhrase))
    }

    /// Gives each word of `transcript` with a number of `texts` its new text, in each file. An empty text removes it.
    private mutating func setTexts(_ texts: [Int: String], in transcript: TranscriptID) {
        for (file, anchors) in transcripts[transcript]?.words ?? [:]
        where anchors.all.contains(where: { texts[$0.number] != nil }) {
            let kept = anchors.all.compactMap { anchor -> Anchor? in
                guard let text = texts[anchor.number] else { return anchor }
                return text.isEmpty ? nil : Anchor(number: anchor.number, range: anchor.range, text: text)
            }
            setWords(kept, file: file, transcript: transcript)
        }
    }

    /// Replaces `units`, words of one transcript next to each other, by words with `texts`, and returns the occurrences
    /// of the new words in the clip of the old ones. In each file, the new words share the time of the old ones there,
    /// by the length of their texts. Only the part counts that is in the window of each clip that shows an old word, so
    /// each of these clips shows each new word. A text of an old word keeps its number. Each other text gets a new
    /// number, so an old occurrence names no other word, but an undo or a removal gives the largest numbers free. New
    /// numbers follow each other only for words that are next to each other: `cutWords` joins such words.
    private mutating func share(_ units: ArraySlice<SpokenWord>, among texts: [String])
        throws(SessionError) -> [WordOccurrence]
    {
        let (transcript, clip) = (units.first!.occurrence.word.transcript, units.first!.occurrence.clip)
        guard units.allSatisfy({ $0.occurrence.clip == clip }) else { throw .correctionCrossesBorder }
        guard texts.count <= Self.correctionLimit else { throw .noRoomForWords }
        let files = transcripts[transcript]?.words ?? [:]

        let largest = files.values.flatMap(\.all).map(\.number).max() ?? 0
        guard largest < Int.max - texts.count else { throw .noRoomForWords }
        // One number stays free before the first new word, and one at each kept word after it.
        var last = largest + 1
        var left = units
        let numbers = texts.map { text -> Int in
            if let same = left.firstIndex(where: { $0.text == text }) {
                left = left[(same + 1)...]
                if last > largest + 1 { last += 1 }
                return units[same].occurrence.word.number
            }
            last += 1
            return last
        }

        let windows = Dictionary(grouping: tracks.flatMap(\.clips).map { (clip: $0.id, window: rootWindow(of: $0)) }) {
            $0.window.file
        }
        let replaced = Set(units.map(\.occurrence.word.number))
        let size = texts.map(\.count).reduce(0, +)
        var changed: [FileID: [Anchor]] = [:]
        var occurrences: [WordOccurrence] = []
        for (file, anchors) in files {
            let old = anchors.all.filter { replaced.contains($0.number) }
            guard !old.isEmpty else { continue }
            guard old.count == replaced.count else { throw .correctionCrossesBorder }
            let clips = (windows[file] ?? []).filter { item in
                old.contains { item.window.frames.contains($0.midpoint) }
            }
            let time = clips.reduce(old.map(\.range.lowerBound).min()!..<old.map(\.range.upperBound).max()!) {
                $0.clamped(to: $1.window.frames)
            }
            let length = (time.upperBound - time.lowerBound).count
            var done = 0
            var new: [Anchor] = []
            for (number, text) in zip(numbers, texts) {
                let start = time.lowerBound + Frames(length * done / size)
                done += text.count
                let end = time.lowerBound + Frames(length * done / size)
                guard start < end else { throw .noRoomForWords }
                new.append(Anchor(number: number, range: start..<end, text: text))
            }
            if clips.contains(where: { $0.clip == clip }) {
                occurrences = new.map {
                    WordOccurrence(
                        word: WordID(transcript: transcript, number: $0.number), fileStart: $0.range.lowerBound,
                        clip: clip)
                }
            }
            changed[file] = anchors.all.filter { !replaced.contains($0.number) } + new
        }
        for (file, anchors) in changed { setWords(anchors, file: file, transcript: transcript) }
        return occurrences
    }
}
