import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Observation

/// The search of the Transcript tab (decision 0023). `SessionWindow` changes it.
@Observable @MainActor final class TranscriptFind {
    enum Step { case next, previous }

    fileprivate(set) var query = ""
    /// The matches of the last result as ranges of units, or nil before the first one.
    fileprivate(set) var matches: [Range<Int>]?
    /// True while `matches` are those of `query` in the shown text. Else the count can show, but no index of a match
    /// goes in the text.
    @ObservationIgnored fileprivate var isCurrent = false
    /// The match that is the selection of the pane, or nil.
    fileprivate(set) var place: Int?
    /// The units of the match that is the selection of the pane, or nil while `matches` are not those of the shown text.
    var shownMatch: Range<Int>? {
        guard isCurrent, let place else { return nil }
        return matches?[place]
    }
    @ObservationIgnored weak var field: TranscriptSearchField?
    /// True from Find in Transcript until the field has the focus. The field may not exist yet.
    @ObservationIgnored fileprivate(set) var focusRequest = false
    /// VoiceOver says a text, and the pause before it says the count of a typed query. Tests give their own.
    @ObservationIgnored var announce: (String) -> Void = { postAnnouncement($0, priority: .high) }
    @ObservationIgnored var typingPause: @MainActor () async -> Void = {
        try? await Task.sleep(for: .milliseconds(500))
    }
    /// The words of the text that the pane shows, or nil after a new text until its build ends.
    @ObservationIgnored fileprivate var search: TranscriptSearch?
    @ObservationIgnored fileprivate(set) var build: Task<Void, Never>?
    @ObservationIgnored fileprivate var countTask: Task<Void, Never>?
    /// The typed query has not selected its first match yet.
    @ObservationIgnored fileprivate var typed = false
    /// Typing showed the match, and no step went to it.
    @ObservationIgnored fileprivate var showing = false
    /// The last step that came while the text or the search was not ready.
    @ObservationIgnored fileprivate(set) var waiting: Step?

    /// True while the user types in the field.
    var fieldHasFocus: Bool {
        guard let editor = field?.currentEditor() else { return false }
        return editor.window?.firstResponder === editor
    }

    /// "17 matches", or nil with no result.
    var countText: String? {
        guard let count = matches?.count else { return nil }
        return count == 0
            ? L10n.transcriptFindNone.text
            : L10n.counted(count, one: .transcriptFindCountOne, many: .transcriptFindCount)
    }

    /// "3 of 17" while the selection is a match, else the count.
    var placeText: String? {
        guard let place, let count = matches?.count else { return countText }
        return L10n.transcriptFindPlace.format(place + 1, count)
    }
}

extension SessionWindow {
    var canFindInTranscript: Bool { studio?.session.transcriptNames.isEmpty == false }

    /// The state of Find Next, Find Previous, and the two buttons.
    var canStepFind: Bool {
        showsInspector && inspectorTab == .transcript && transcriptFind.matches?.isEmpty == false
    }

    /// Edit > Find in Transcript: shows the tab and gives the focus to the field.
    func findInTranscript() {
        guard canFindInTranscript, openTranscriptTab() else { return }
        transcriptFollow.focusRequest = false
        transcriptFind.focusRequest = true
        focusFind()
    }

    /// Gives the focus to the field and selects its text, when it is in the window.
    func focusFind() {
        guard let field = transcriptFind.field, let window, field.window === window else { return }
        transcriptFind.focusRequest = false
        field.selectText(nil)
    }

    /// Esc in the field: the text takes the focus, and the query and the selection stay.
    func leaveFind() {
        transcriptFind.showing = false
        if let pane = transcriptFollow.pane { window?.makeFirstResponder(pane) }
    }

    /// The text of the field changed: its first match at or after the playhead shows.
    func typeFind(_ query: String) {
        let find = transcriptFind
        guard query != find.query else { return }
        (find.query, find.isCurrent) = (query, false)
        (find.typed, find.showing, find.waiting) = (true, true, nil)
        runFind()
        transcriptFollow.pane?.markMatch()
    }

    /// The pane shows the text of the session again. With `changed`, it is a new text, so the search and its unit
    /// ranges are old.
    func findTextApplied(changed: Bool) {
        let find = transcriptFind
        if changed {
            find.build?.cancel()
            (find.build, find.search, find.isCurrent) = (nil, nil, false)
        }
        if !find.isCurrent || find.waiting != nil {
            runFind()
        } else {
            updateFindPlace()
        }
    }

    /// Searches the shown text, then shows the match of a typed query and runs the step that waits. While the pane
    /// has no text of the session revision, the next apply calls it again.
    private func runFind() {
        let find = transcriptFind
        guard !find.query.isEmpty else {
            find.build?.cancel()
            find.countTask?.cancel()
            (find.build, find.search, find.matches, find.place) = (nil, nil, nil, nil)
            (find.isCurrent, find.typed, find.waiting) = (true, false, nil)
            return
        }
        guard let pane = transcriptFollow.pane, let text = pane.currentText else { return }
        guard let search = find.search else { return buildSearch(text) }
        let matches = search.matches(find.query)
        if matches != find.matches { find.matches = matches }
        find.isCurrent = true
        updateFindPlace()
        if find.typed {
            find.typed = false
            if let playhead = studio?.playhead, !matches.isEmpty {
                let first = matches.first { text.units[$0.lowerBound].frames.lowerBound >= playhead }
                pane.pick(first ?? matches[0])
            }
            sayCount()
        }
        if let step = find.waiting {
            find.waiting = nil
            stepFind(step)
        }
    }

    private func buildSearch(_ text: TranscriptText) {
        let find = transcriptFind
        guard find.build == nil else { return }
        find.build = Task { [weak self] in
            let search = await Self.search(text)
            // A cancel comes on the main actor, so a build of an old text ends here.
            guard !Task.isCancelled, let self else { return }
            (find.build, find.search) = (nil, search)
            runFind()
        }
    }

    @concurrent nonisolated private static func search(_ text: TranscriptText) async -> TranscriptSearch {
        TranscriptSearch(text)
    }

    /// Sets the place from the selection of the pane, and marks its match.
    func updateFindPlace() {
        let find = transcriptFind
        guard find.isCurrent, let matches = find.matches, let pane = transcriptFollow.pane,
            let text = pane.currentText
        else { return }
        let selected = pane.selectedText
        let place = matches.firstIndex { text.units[$0.lowerBound].text.lowerBound >= selected.lowerBound }
            .flatMap { !selected.isEmpty && text.range(of: matches[$0]) == selected ? $0 : nil }
        if place != find.place { find.place = place }
        pane.markMatch()
    }

    /// Find Next and Find Previous: selects the first match after the selection, or the last one before it, and puts
    /// the playhead at its start. The first Next after typing goes to the match that shows.
    func stepFind(_ step: TranscriptFind.Step) {
        let find = transcriptFind
        guard !find.query.isEmpty, let pane = transcriptFollow.pane else { return }
        guard find.isCurrent, let text = pane.currentText, let matches = find.matches else {
            find.waiting = step
            return
        }
        guard !matches.isEmpty else { return beep() }
        let selected = pane.selectedText
        let place =
            switch step {
            case .next where find.showing && find.place != nil: find.place!
            case .next: matches.firstIndex { text.range(of: $0).lowerBound >= selected.upperBound } ?? 0
            case .previous:
                matches.lastIndex { text.range(of: $0).upperBound <= selected.lowerBound } ?? matches.count - 1
            }
        find.showing = false
        // The seek can scroll to the old current unit, so the match scrolls into view after it.
        transport(.seek(.frame(text.units[matches[place].lowerBound].frames.lowerBound)))
        pane.pick(matches[place])
        // Not the text of the range: a match over two paragraphs of a speech has a header in it.
        let shown = text.string as NSString
        let words = text.units[matches[place]].map { shown.substring(with: NSRange($0.text)) }.joined(separator: " ")
        find.announce("\(words), \(L10n.transcriptFindPlace.format(place + 1, matches.count))")
    }

    /// VoiceOver says the count of a typed query after a pause with no letter.
    private func sayCount() {
        let find = transcriptFind
        find.countTask?.cancel()
        find.countTask = Task {
            await find.typingPause()
            guard !Task.isCancelled, let text = find.countText else { return }
            find.announce(text)
        }
    }
}
