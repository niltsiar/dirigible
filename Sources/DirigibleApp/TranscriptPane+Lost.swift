import DirigibleCore
import DirigibleTimeline

/// The row under the text (decision 0023): the other words that Cut removes with the range of the pane.
extension TranscriptTextView {
    /// Counts the other words off the main actor, then shows them. The row keeps its text until the count ends.
    func countLost() {
        guard let lost = model?.transcriptLost, let own = lost.ownRange, let text = currentText,
            let session = model?.studio?.session
        else { return }
        lost.count?.cancel()
        lostCounts += 1
        lost.count = Task { [weak self] in
            let words = await Self.lostWords(own.marks, own.words, text, session)
            // A cancel comes on the main actor, so the count of an old range or an old text ends here.
            guard !Task.isCancelled, let self, let lost = self.model?.transcriptLost else { return }
            if lost.words != words { lost.words = words }
            guard lost.ownRange?.speaks == true else { return }
            lost.ownRange?.speaks = false
            if !words.isEmpty { lost.announce(lost.line) }
        }
    }

    /// Ends the count and empties the row.
    func dropOwnRange() {
        guard let lost = model?.transcriptLost else { return }
        lost.count?.cancel()
        (lost.count, lost.ownRange) = (nil, nil)
        if !lost.words.isEmpty { lost.words = "" }
    }

    /// The list of the words that Cut of `marks` removes and that are not in `words`.
    @concurrent nonisolated static func lostWords(
        _ marks: Marks, _ words: [TrackID: Set<WordID>], _ text: TranscriptText, _ session: Session
    ) async -> String {
        guard let scope = marks.rippleScope(selectedOnly: false, in: session) else { return "" }
        let named = text.units.filter { words[$0.track]?.contains($0.occurrence.word) == true }.map(\.occurrence)
        return session.wordList(session.wordsLost(in: [scope.range], naming: Set(named), on: scope.named))
    }
}
