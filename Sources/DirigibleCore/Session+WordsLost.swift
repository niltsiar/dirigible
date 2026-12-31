/// The other words that a cut of words removes (decision 0055).
extension Session {
    /// The words with their middle in `ranges` that a cut removes and that are not in `named`, in timeline order.
    /// `namedTracks` are the tracks that the cut names. These do not count: a named word that also shows under another
    /// clip, a word with its middle in a named word of its track (a second transcript), and a word with the text of a
    /// named word at the same time (bleed).
    package func wordsLost(
        in ranges: [Range<Frames>], naming named: Set<WordOccurrence>, on namedTracks: [TrackID]
    ) -> [SpokenWord] {
        let cutting = cuttingTracks(tracks.map(\.id), naming: namedTracks)
        var words: [CutWord] = []
        for track in tracks where cutting.contains(track.id) {
            for clip in track.clips {
                for range in ranges where range.overlaps(clip.range) {
                    words += self.words(under: clip, of: track.id, in: range.clamped(to: clip.range), naming: named)
                }
            }
        }
        words.sort {
            ($0.word.range.lowerBound, $0.word.occurrence.word) < ($1.word.range.lowerBound, $1.word.occurrence.word)
        }
        let numbers = Set(named.map(\.word))
        var isLost = words.map { !numbers.contains($0.word.occurrence.word) }
        // The words that can overlap the next one: with the words in the order of their starts, one pass finds each pair.
        var open: [Int] = []
        for (index, item) in words.enumerated() {
            open.removeAll { words[$0].word.range.upperBound < item.word.range.lowerBound }
            for other in open where words[other].isNamed != item.isNamed {
                if item.isNamed {
                    if item.covers(words[other]) { isLost[other] = false }
                } else if words[other].covers(item) {
                    isLost[index] = false
                }
            }
            open.append(index)
        }
        return words.indices.filter { isLost[$0] }.map { words[$0].word }
    }

    /// The words of each speaker in the order of the tracks, with their count first: "Guest (4): yes and then we;
    /// Producer (2): right so".
    package func wordList(_ words: [SpokenWord]) -> String {
        let spoken = Dictionary(grouping: words, by: \.track)
        return tracks.compactMap { track in
            spoken[track.id].map { "\(track.name) (\($0.count)): \($0.map(\.text).joined(separator: " "))" }
        }.joined(separator: "; ")
    }

    /// The words under `clip` with their middle in `part`, a timeline range inside the clip.
    private func words(
        under clip: Clip, of track: TrackID, in part: Range<Frames>, naming named: Set<WordOccurrence>
    ) -> [CutWord] {
        let (root, file) = rootWindow(of: clip)
        let shift = clip.start - file.lowerBound
        return transcripts.values.flatMap { transcript -> [CutWord] in
            let window = (part.lowerBound - shift)..<(part.upperBound - shift)
            return (transcript.words?[root]?.anchors(midpointIn: window) ?? []).map { anchor in
                let occurrence = WordOccurrence(
                    word: WordID(transcript: transcript.id, number: anchor.number),
                    fileStart: anchor.range.lowerBound, clip: clip.id)
                let shown = anchor.range.clamped(to: file)
                return CutWord(
                    word: SpokenWord(
                        occurrence: occurrence, track: track, text: anchor.text,
                        range: (shown.lowerBound + shift)..<(shown.upperBound + shift)),
                    middle: anchor.midpoint + shift, isNamed: named.contains(occurrence))
            }
        }
    }
}

private struct CutWord {
    let word: SpokenWord
    let middle: Frames
    let isNamed: Bool

    /// True when `other` is the speech of this named word in a second transcript or in another microphone.
    func covers(_ other: CutWord) -> Bool {
        if word.track == other.word.track, word.range.contains(other.middle) { return true }
        return word.range.overlaps(other.word.range)
            && Session.searchWords(word.text) == Session.searchWords(other.word.text)
    }
}
