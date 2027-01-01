import DirigibleAudio
import DirigibleCore

/// What a count of places looks for, in which session.
struct PlaceQuery: Equatable, Sendable {
    let phrase: String
    let newText: String
    let revision: Int
}

/// The button and the list of Correct All (decision 0023, Transcript pane: correct).
extension TranscriptCorrection {
    /// The places that can change, by the last count.
    var places: Int { counted?.places ?? 0 }
    var canCorrectAll: Bool { isChanged && !isRemoval && places > 1 }

    /// The old and the new words of Correct All: those of the popover. A subtitle holds more than the wrong word, so
    /// there they are the part that the user changed, or nil with no old or no new word in it.
    private var phrases: (old: String, new: String)? {
        let old = texts.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        let new = text.split(whereSeparator: \.isWhitespace)
        guard texts.contains(where: \.isPhrase) else {
            // An unchanged text has no new words, so the count is that of a removal: each place of the old ones.
            return (old.joined(separator: " "), isChanged ? new.joined(separator: " ") : "")
        }
        let start = zip(old, new).prefix(while: { $0 == $1 }).count
        let end = zip(old[start...].reversed(), new[start...].reversed()).prefix(while: { $0 == $1 }).count
        let was = old[start..<(old.count - end)].joined(separator: " ")
        let now = new[start..<(new.count - end)].joined(separator: " ")
        return was.hasLetterOrDigit && now.hasLetterOrDigit ? (was, now) : nil
    }

    fileprivate func query(in studio: Studio) -> PlaceQuery? {
        phrases.map { PlaceQuery(phrase: $0.old, newText: $0.new, revision: studio.sessionRevision) }
    }
}

extension SessionWindow {
    /// Counts the places of the typed text for the button, off the main actor. One count runs at a time, and its end
    /// counts again when the text or the session changed.
    func countPlaces() {
        guard let correction = transcriptCorrection, correction.counting == nil, let studio else { return }
        let wanted = correction.query(in: studio)
        guard let query = wanted, query != correction.counted?.query else {
            if wanted == nil { correction.counted = nil }
            correction.popover?.showNote()
            if correction.opensList { openCorrectAll() }
            return
        }
        let session = studio.session
        correction.counting = Task { [weak self] in
            let places = await Self.places(of: query, in: session)
            correction.counted = (query, places)
            correction.counting = nil
            guard let self, self.transcriptCorrection === correction else { return }
            self.countPlaces()
        }
    }

    /// The places of `query` that can change. A text that the session refuses changes none.
    @concurrent nonisolated private static func places(of query: PlaceQuery, in session: Session) async -> Int {
        guard let text = try? CorrectedText(query.newText) else { return 0 }
        return session.correctionPlaces(of: query.phrase, to: text).count(where: { $0.reason == nil })
    }

    /// The button and Option-Return in the popover: opens the list, and changes nothing. While the count of the typed
    /// text runs, its end opens the list.
    func openCorrectAll() {
        guard let correction = transcriptCorrection, let studio else { return }
        let wanted = correction.query(in: studio)
        correction.opensList = wanted != correction.counted?.query
        guard !correction.opensList else { return countPlaces() }
        guard correction.canCorrectAll, canEdit, !dialogShowing, let query = wanted,
            let list = try? CorrectAllList(query.phrase, to: query.newText)
        else { return beep() }
        // A popover stays over a sheet of its window.
        correction.hidePopover()
        correction.list = list
    }

    /// The button of the list, or Return: corrects the places with their box on, and ends the correction.
    func applyCorrectAll() {
        guard let list = transcriptCorrection?.list, let studio, let count = list.apply(in: studio) else {
            return beep()
        }
        endCorrection()
        transcriptFind.announce(
            L10n.counted(count, one: .announceCorrectAllOne, many: .announceCorrectAll, text: list.strings))
    }

    /// Cancel or Esc in the list.
    func cancelCorrectAll() { transcriptCorrection?.list = nil }

    /// The sheet is gone, and its window has the keys again: the popover comes back with its text. When the correction
    /// ended, the text takes the focus.
    func correctAllClosed() {
        if transcriptCorrection == nil { focusTranscript() } else { focusCorrection() }
    }
}
