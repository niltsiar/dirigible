import AppKit
import DirigibleCore
import DirigibleTimeline

/// Select and cut by words (run transcript-1, landing 2, criteria P7 to P10, P16). The timeline
/// selection is the one source of the range: a user selection in the pane writes it, and a change
/// by any other writer clears the pane selection and shows as a tint.
extension TranscriptTextView {
    /// Every selection path comes here (U47). A selection of one character or more snaps to whole
    /// units in one range and writes the timeline range on each track that does not follow and on
    /// the track of each selected unit (decision 0073); with no unit in it, it clears the range. A
    /// caret and a selection that the pane sets itself write nothing.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        defer {
            model?.updateFindPlace()
            updateCanCorrect()
        }
        let spans = ranges.map(\.rangeValue)
        let (lower, upper) = (spans.map(\.location).min() ?? 0, spans.map(NSMaxRange).max() ?? 0)
        guard !selfSelecting, upper > lower, let text = currentText, let session = model?.studio?.session else {
            return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        let value = max(0, lower - noticeLength)..<max(0, upper - noticeLength)
        guard let snapped = text.snapped(value), let frames = text.frames(inText: value) else {
            super.setSelectedRanges(
                [NSValue(range: NSRange(location: lower, length: 0))], affinity: affinity,
                stillSelecting: stillSelecting)
            return writeRange(.none)
        }
        let range = NSRange(location: noticeLength + snapped.lowerBound, length: snapped.count)
        super.setSelectedRanges([NSValue(range: range)], affinity: affinity, stillSelecting: stillSelecting)
        let units = text.units[text.unitIndexes(touching: snapped)]
        let tracks = session.cuttingTracks(session.tracks.map(\.id), naming: units.map(\.track))
        let marks = Marks(
            inPoint: frames.lowerBound, outPoint: frames.upperBound, tracks: Set(tracks),
            trackSource: .words(Set(units.map(\.track))))
        writeRange(.range(marks))
        guard !stillSelecting else { return }
        let words = Dictionary(grouping: units, by: \.track).mapValues { Set($0.map(\.occurrence.word)) }
        model?.transcriptLost.ownRange = TranscriptLost.OwnRange(marks: marks, words: words, speaks: !picking)
        countLost()
    }

    private func writeRange(_ selection: Selection) {
        dropOwnRange()
        wrote = selection
        if model?.timeline.selection != selection { model?.timeline.selection = selection }
    }

    /// Shows the timeline selection: a change that the pane did not write clears the pane
    /// selection, and the range tints its units.
    func show(_ selection: Selection) {
        guard selection != shownSelection else { return }
        shownSelection = selection
        if selection.marks != model?.transcriptLost.ownRange?.marks { dropOwnRange() }
        if selection != wrote, selectedRange().length > 0 {
            selfSelecting = true
            setSelectedRange(NSRange(location: selectedRange().location, length: 0))
            selfSelecting = false
            wrote = nil
            moveEnds = nil
        }
        tint()
    }

    /// Tints each unit of a range track whose midpoint is inside the range (P9), with the
    /// selection color of the lanes. A rendering attribute changes no text and no selection. Only
    /// the runs that differ from the runs on screen change, so a drag step costs the size of the
    /// step. `replaced` is true after a storage replacement, which drops all attributes.
    ///
    /// The match of the search has the find color over the tint. Both are the background, so the tint comes back where a
    /// mark goes. AppKit draws the color of the selection over both, so the selection of a match has no color.
    func tint(replaced: Bool = false) {
        guard let manager = textLayoutManager else { return }
        let hadMatch = !matchMarks.isEmpty
        if replaced {
            manager.removeRenderingAttribute(.backgroundColor, for: manager.documentRange)
            manager.removeRenderingAttribute(.foregroundColor, for: manager.documentRange)
            redraw(manager.documentRange)
            (tinted, matchMarks) = ([], [])
        }
        var runs: [Range<Int>] = []
        if let text = shown?.text, let session = model?.studio?.session,
            let range = shownSelection?.marks?.selection(in: session)
        {
            runs = text.tintRuns(range.range, tracks: Set(range.tracks))
        }
        let marks = shownMatchRuns
        if marks.isEmpty == hadMatch {
            selectedTextAttributes = marks.isEmpty ? Self.plainSelection : [.backgroundColor: NSColor.clear]
        }
        let gone = marks == matchMarks ? [] : matchMarks
        for mark in gone {
            guard let span = textRange(of: mark) else { continue }
            manager.removeRenderingAttribute(.backgroundColor, for: span)
            manager.removeRenderingAttribute(.foregroundColor, for: span)
            redraw(span)
        }
        let (old, new) = (Set(tinted), Set(runs))
        for run in tinted where !new.contains(run) {
            guard let span = textRange(of: run) else { continue }
            manager.removeRenderingAttribute(.backgroundColor, for: span)
            redraw(span)
        }
        for run in runs where !old.contains(run) || gone.contains(where: { $0.overlaps(run) }) {
            guard let span = textRange(of: run) else { continue }
            manager.addRenderingAttribute(
                .backgroundColor, value: NSColor.unemphasizedSelectedContentBackgroundColor, for: span)
            redraw(span)
        }
        for mark in marks {
            guard let span = textRange(of: mark) else { continue }
            manager.addRenderingAttribute(.backgroundColor, value: NSColor.findHighlightColor, for: span)
            manager.addRenderingAttribute(.foregroundColor, value: NSColor.black, for: span)
            redraw(span)
        }
        (tinted, matchMarks) = (runs, marks)
    }

    /// Moves the find color to the match that is the selection now.
    func markMatch() {
        if shownMatchRuns != matchMarks { tint() }
    }

    /// The words of the match that is the selection. A match over two paragraphs has a header between its runs.
    private var shownMatchRuns: [Range<Int>] {
        guard let text = shown?.text, let units = model?.transcriptFind.shownMatch else { return [] }
        return text.runs(of: units)
    }

    /// Redraws the views of the paragraphs of `span` that are in view: AppKit does not redraw them when a rendering
    /// attribute changes. A paragraph that comes into view later is drawn then.
    private func redraw(_ span: NSTextRange) {
        guard let manager = textLayoutManager, let visible = manager.textViewportLayoutController.viewportRange,
            let part = span.intersection(visible)
        else { return }
        let views = subviews.flatMap(\.subviews)
        for frame in segmentFrames(of: part) {
            for view in views where convert(view.bounds, from: view).intersects(frame) { view.needsDisplay = true }
        }
    }

    /// The text range `range` of the value, as a range of the layout manager.
    func textRange(of range: Range<Int>) -> NSTextRange? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
            let start = content.location(manager.documentRange.location, offsetBy: noticeLength + range.lowerBound),
            let end = content.location(start, offsetBy: range.count)
        else { return nil }
        return NSTextRange(location: start, end: end)
    }

    // MARK: Key moves (P8)

    /// Shift-Left (-1) and Shift-Right (+1) with the focus in the pane: the active end of the
    /// selection moves by one unit.
    func moveSelectionEnd(by step: Int) { moveEnd { $0 + step } }

    override func moveUpAndModifySelection(_ sender: Any?) {
        guard let text = currentText else { return super.moveUpAndModifySelection(sender) }
        moveEnd { text.previousSentenceBoundary(before: $0) }
    }

    override func moveDownAndModifySelection(_ sender: Any?) {
        guard let text = currentText else { return super.moveDownAndModifySelection(sender) }
        moveEnd { text.nextSentenceBoundary(after: $0) }
    }

    /// Moves the active end to the unit boundary that `move` gives, and says the word count. A
    /// move that leaves no unit puts the insertion point there and clears the range.
    private func moveEnd(_ move: (Int) -> Int) {
        guard let text = currentText, !text.units.isEmpty else { return }
        let selected = selectedRange()
        let ends: (anchor: Int, active: Int)
        if let last = moveEnds, last.range == selected {
            ends = (last.anchor, last.active)
        } else {
            let start = max(0, selected.location - noticeLength)
            let units = text.unitIndexes(touching: start..<start + selected.length)
            ends = (units.lowerBound, selected.length > 0 ? units.upperBound : units.lowerBound)
        }
        let anchor = ends.anchor
        let active = min(max(0, move(ends.active)), text.units.count)
        let (low, high) = (min(anchor, active), max(anchor, active))
        if low == high {
            let location =
                low < text.units.count ? text.units[low].text.lowerBound : text.units[low - 1].text.upperBound
            setSelectedRange(NSRange(location: noticeLength + location, length: 0))
            writeRange(.none)
        } else {
            let start = text.units[low].text.lowerBound
            setSelectedRange(
                NSRange(location: noticeLength + start, length: text.units[high - 1].text.upperBound - start))
        }
        moveEnds = (anchor, active, selectedRange())
        scrollRangeToVisible(selectedRange())
        announced = high - low
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [
                .announcement: L10n.counted(high - low, one: .transcriptSelectedOne, many: .transcriptSelected),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }

    // MARK: Copy and Cut (P16, P10)

    /// Copy of the window, and the words of the range as plain text on the pasteboard.
    override func copy(_ sender: Any?) {
        let words = rangeText()
        model?.run(.copy)
        if let words { put(words) }
    }

    /// Cut of the window (a ripple of all tracks that names the tracks of the range), and the words
    /// of the range as plain text on the pasteboard. A refused Cut makes no edit and writes no text.
    override func cut(_ sender: Any?) {
        guard let model, let studio = model.studio else { return }
        let (words, revision) = (rangeText(), studio.sessionRevision)
        model.run(.cut)
        if let words, studio.sessionRevision != revision { put(words) }
    }

    /// The text of the units that the timeline range tints, or nil with no range or no such unit.
    private func rangeText() -> String? {
        guard let text = currentText, let model, let session = model.studio?.session,
            let range = model.timeline.selection.marks?.selection(in: session)
        else { return nil }
        return text.copyText(range.range, tracks: Set(range.tracks))
    }

    private func put(_ words: String) {
        pasteboard.clearContents()
        pasteboard.setString(words, forType: .string)
    }
}
