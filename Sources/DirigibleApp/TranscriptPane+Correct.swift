import AppKit
import DirigibleCore
import DirigibleTimeline

/// The start and the place of a correction in the pane (decision 0023).
extension TranscriptTextView {
    /// The units that Correct Words takes: the selected ones, or the one at the text cursor, also at its end. Nil with
    /// no word, with words of two tracks or two transcripts, and over the limit of one correction.
    func correctionUnits() -> Range<Int>? {
        guard let text = currentText else { return nil }
        var range = selectedText
        if range.isEmpty {
            let at = range.lowerBound
            guard let unit = [at, at - 1].lazy.compactMap({ text.unit(atTextLocation: $0) }).first else { return nil }
            range = unit.text
        }
        let found = text.unitIndexes(touching: range)
        guard !found.isEmpty, found.count <= Session.correctionLimit else { return nil }
        let first = text.units[found.lowerBound]
        let together = text.units[found].allSatisfy {
            $0.track == first.track && $0.occurrence.word.transcript == first.occurrence.word.transcript
        }
        return together ? found : nil
    }

    /// Keeps the last state while the text is old, so the menu item does not flicker at each edit.
    func updateCanCorrect() {
        guard let follow = model?.transcriptFollow, currentText != nil else { return }
        let can = correctionUnits() != nil
        if can != follow.canCorrect { follow.canCorrect = can }
    }

    /// Return with words selected, or with the text cursor in a word. False on no word: the caller runs the lanes
    /// action. With words selected, the key never goes to the lanes, also when it can correct nothing.
    func returnOnWords(repeats: Bool) -> Bool {
        guard window?.firstResponder === self,
            selectedRange().length > 0 || currentText == nil || correctionUnits() != nil
        else { return false }
        if !repeats { model?.correctWords() }
        return true
    }

    /// Runs after each apply: selects the words of the last correction, and opens or moves the popover.
    func correctionApplied() {
        if !corrected.isEmpty, let text = currentText {
            let units = units(of: corrected, in: text)
            // The words before and after the correction. `pick` makes a new range with the new ones only.
            let words = model?.transcriptLost.ownRange?.words ?? [:]
            corrected = []
            if let units {
                pick(units)
                model?.transcriptLost.add(words)
            }
        }
        updateCanCorrect()
        if correctPending {
            correctPending = false
            model?.correctWords()
        } else {
            showCorrection()
        }
    }

    /// The units of `occurrences`, up to the first word of another track between them.
    private func units(of occurrences: [WordOccurrence], in text: TranscriptText) -> Range<Int>? {
        let wanted = Set(occurrences)
        guard let first = text.units.firstIndex(where: { wanted.contains($0.occurrence) }),
            let last = text.units.lastIndex(where: { wanted.contains($0.occurrence) })
        else { return nil }
        let track = text.units[first].track
        return first..<(text.units[first...last].firstIndex { $0.track != track } ?? last + 1)
    }

    /// Shows the popover of the correction at the part of its words in view, or moves it there. With no such part, it
    /// shows at the top of the text, so the typed text stays in reach. It does not show over the list of Correct All.
    func showCorrection() {
        guard let model, let correction = model.transcriptCorrection, correction.list == nil, window != nil
        else { return }
        var rect = CGRect.null
        if let text = shown?.text, let units = units(of: correction.occurrences, in: text) {
            for frame in segmentFrames(of: text.range(of: units)) { rect = rect.union(frame) }
        }
        rect = rect.intersection(visibleRect)
        if rect.isEmpty { rect = CGRect(x: visibleRect.midX, y: visibleRect.minY, width: 1, height: 1) }
        correction.showPopover(at: rect, of: self, model)
        model.countPlaces()
    }

    /// The menu of the text starts with Correct Words and Record over Selection. A click outside the selection selects
    /// the word under it.
    override func menu(for event: NSEvent) -> NSMenu? {
        if let text = currentText, let unit = unit(at: convert(event.locationInWindow, from: nil)),
            !selectedText.overlaps(unit.text)
        {
            pick(text.unitIndexes(touching: unit.text))
        }
        model?.clickOutsideCorrection()
        let menu = super.menu(for: event) ?? NSMenu()
        let action = #selector(correctSelectedWords(_:))
        if !menu.items.contains(where: { $0.action == action }) {
            let item = NSMenuItem(title: L10n.menuEditCorrectWords.text, action: action, keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            let record = NSMenuItem(
                title: L10n.menuRecordSelection.text, action: #selector(recordOverSelection(_:)), keyEquivalent: "")
            record.target = self
            menu.insertItem(record, at: 1)
            menu.insertItem(.separator(), at: 2)
        }
        return menu
    }

    @objc func correctSelectedWords(_ sender: Any?) { model?.correctWords() }

    @objc func recordOverSelection(_ sender: Any?) { model?.run(TimelineCommand.recordSelection) }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(correctSelectedWords(_:)): return model?.canCorrectWords == true
        case #selector(recordOverSelection(_:)):
            guard let model, model.canEdit, let session = model.studio?.session else { return false }
            return !model.timeline.selection.isEmpty(in: session)
        default: return super.validateMenuItem(menuItem)
        }
    }
}
