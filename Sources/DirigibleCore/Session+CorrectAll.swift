/// The correction of a phrase in all its places (decision 0055, All places).
extension Session {
    /// Gives each place of `phrase` its new text, in one edit, by the rules of `correctWords`. `only` takes the places
    /// with these IDs in the session as it is now, and nil takes all places. Returns the count of the places that
    /// changed, and each place that stays with its reason.
    public mutating func correctAll(
        _ phrase: String, to text: CorrectedText, only: Set<CorrectionPlace.ID>? = nil
    ) -> (corrected: Int, staying: [(place: CorrectionPlace, reason: SessionError)]) {
        let places = places(of: phrase, to: text).filter { only?.contains($0.id) ?? true }
        let (reasons, corrections) = corrections(of: places)
        for changes in corrections { write(changes) }
        let staying = zip(places, reasons).compactMap { place, reason in reason.map { (place: place, reason: $0) } }
        return (places.count - staying.count, staying)
    }

    /// The places that `correctAll` finds, in timeline order, each with the reason when it cannot change.
    package func correctionPlaces(
        of phrase: String, to text: CorrectedText
    ) -> [(place: CorrectionPlace, reason: SessionError?)] {
        let places = places(of: phrase, to: text)
        return zip(places, corrections(of: places).reasons).map { (place: $0, reason: $1) }
    }

    /// For each of `places`, nil or the reason why it cannot change, and the changes of the others by transcript.
    private func corrections(of places: [CorrectionPlace]) -> (reasons: [SessionError?], [WordCorrections]) {
        var corrections = Dictionary(grouping: places.flatMap(\.words), by: \.occurrence.word.transcript)
            .mapValues { WordCorrections(of: $0, in: self) }
        // From the last place to the first, so the parts of an earlier place in the same cue keep their index.
        let reasons = places.reversed().map { place -> SessionError? in
            let transcript = place.words[0].occurrence.word.transcript
            do throws(SessionError) {
                guard place.words.count <= Self.correctionLimit,
                    place.words.allSatisfy({ $0.occurrence.word.transcript == transcript })
                else { throw .wordsNotTogether }
                try corrections[transcript]?.correct(place)
                return nil
            } catch {
                return error
            }
        }
        return (reasons.reversed(), Array(corrections.values))
    }
}

extension WordCorrections {
    /// Gives `place` its new text. The words beside it in its cues keep the text of the corrections so far.
    fileprivate mutating func correct(_ place: CorrectionPlace) throws(SessionError) {
        var parts = place.words.flatMap { text(of: $0).split(whereSeparator: \.isWhitespace).map(String.init) }
        parts.replaceSubrange(place.parts, with: place.newText.split(whereSeparator: \.isWhitespace).map(String.init))
        _ = try correct(place.words, to: parts)
    }
}
