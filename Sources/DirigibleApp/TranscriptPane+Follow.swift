import AppKit
import DirigibleCore
import DirigibleTimeline

/// The click and Return in a header (run transcript-1, landing 2, criteria P5, P21).
extension TranscriptTextView {
    /// A click at `point` (view coordinates) puts the playhead at the start of the unit under it, or of the first unit
    /// under a header. A track name and the space after a line do not seek. The click makes no range.
    func click(at point: NSPoint) {
        guard let unit = unit(at: point) ?? headerUnit(at: point) else { return }
        clicked = unit.text
        // Else the seek turns the follow on and scrolls to the word of the old playhead.
        model?.transcriptFollow.isOn = true
        model?.transport(.seek(.frame(unit.frames.lowerBound)))
    }

    /// The unit that has a line fragment at `point`. The point past the end of a line gives the
    /// character before it, so the line fragment decides.
    func unit(at point: NSPoint) -> TranscriptText.Unit? {
        guard let text = currentText else { return nil }
        let index = characterIndexForInsertion(at: point) - noticeLength
        return [index, index - 1].lazy.compactMap { text.unit(atTextLocation: $0) }
            .first { unit in segmentFrames(of: unit.text).contains { $0.contains(point) } }
    }

    /// The first unit of the paragraph whose header has its text at `point`.
    private func headerUnit(at point: NSPoint) -> TranscriptText.Unit? {
        guard let text = currentText else { return nil }
        let index = characterIndexForInsertion(at: point) - noticeLength
        guard let header = text.headers.first(where: { index <= $0.range.upperBound }),
            segmentFrames(of: header.range).contains(where: { $0.contains(point) })
        else { return nil }
        return text.headerUnit(atTextLocation: index)
    }

    /// The top of the visible text, in the coordinates of the text.
    var scrollOrigin: Double { Double(enclosingScrollView?.contentView.bounds.origin.y ?? 0) }

    /// Scrolls the first current unit to about one third from the top (P4). The scroll is the
    /// follow's own: it does not turn the follow off. The follow waits while the user types in the find field or in a
    /// correction, so the words stay in view.
    func scrollToCurrent() {
        guard let model, !model.transcriptFind.fieldHasFocus, model.transcriptCorrection == nil else { return }
        scrollToMarked()
    }

    private func scrollToMarked() {
        guard let target = marked.first(where: { !segmentFrames(of: $0).isEmpty }) else { return }
        scrollToThird(target)
    }

    /// Scrolls the first line of `range` to about one third from the top. TextKit estimates the height of text that it
    /// did not lay out, and the layout at the new place corrects it, so this scrolls again until the place stays.
    func scrollToThird(_ range: Range<Int>) {
        guard let clip = enclosingScrollView?.contentView else { return }
        var last: Double?
        for _ in 0..<5 {
            guard let line = segmentFrames(of: range).first else { return }
            let most = max(0, frame.height - clip.bounds.height)
            let origin = min(max(0, line.minY - clip.bounds.height / 3), most)
            guard origin != last else { return }
            moveScroll(to: origin)
            textLayoutManager?.textViewportLayoutController.layoutViewport()
            last = origin
        }
    }

    /// Scrolls the first word of `range` on `tracks` to about one third from the top. A word in view stays in its place.
    func showWords(in range: Range<Frames>, on tracks: [TrackID]) {
        let words = shown?.text.units.filter { tracks.contains($0.track) && $0.frames.overlaps(range) } ?? []
        guard let first = words.min(by: { $0.frames.lowerBound < $1.frames.lowerBound }),
            let target = segmentFrames(of: first.text).first, !visibleRect.contains(target)
        else { return }
        scrollToThird(first.text)
    }

    private func moveScroll(to origin: CGFloat) {
        guard let scroll = enclosingScrollView, abs(scroll.contentView.bounds.origin.y - origin) >= 0.5 else { return }
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: origin))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// A new pane shows the current word when the follow is on. Else, or with no current word, it shows the text where
    /// the last pane left it (P4).
    func restoreScroll() {
        guard !scrollRestored, let follow = model?.transcriptFollow else { return }
        scrollRestored = true
        if follow.isOn, !marked.isEmpty {
            scrollToMarked()
        } else if let origin = follow.scrollOrigin {
            layoutSubtreeIfNeeded()
            moveScroll(to: origin)
        }
    }

    /// A scroll by the user (wheel, trackpad, scroller) turns the follow off.
    @objc func userScrolled() { model?.transcriptFollow.isOn = false }

    override func scrollWheel(with event: NSEvent) {
        if event.momentumPhase.isEmpty, event.deltaY != 0 || event.scrollingDeltaY != 0 { userScrolled() }
        super.scrollWheel(with: event)
    }

    /// Return with the insertion point in a header puts the playhead at the first unit of its
    /// paragraph. False when the key is not for the pane: the caller runs the lanes action.
    func returnInHeader() -> Bool {
        let selection = selectedRange()
        guard window?.firstResponder === self, selection.length == 0,
            let text = currentText, selection.location >= noticeLength,
            let unit = text.headerUnit(atTextLocation: selection.location - noticeLength)
        else { return false }
        model?.transport(.seek(.frame(unit.frames.lowerBound)))
        return true
    }

    /// A click seeks only as a single click with no Shift that leaves a caret. A drag, a double
    /// click, and a Shift-click select words.
    static func seeksOnClick(clickCount: Int, shift: Bool, selection: NSRange) -> Bool {
        clickCount == 1 && !shift && selection.length == 0
    }

    /// `super.mouseDown` runs the whole gesture, so the seek comes after it: a seek while the
    /// button is down turns the follow on and scrolls the text under the drag.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
        if Self.seeksOnClick(
            clickCount: event.clickCount, shift: event.modifierFlags.contains(.shift), selection: selectedRange())
        {
            click(at: point)
        }
        // A Control-click saved in `menu(for:)`, and its menu can open the next correction.
        if !event.modifierFlags.contains(.control) { model?.clickOutsideCorrection() }
    }

    /// AppKit gives a plain key to a text before the menu. A read-only text drops the key, and Return also takes the
    /// focus away, so the text asks the menu first.
    override func keyDown(with event: NSEvent) {
        if NSApp.mainMenu?.performKeyEquivalent(with: event) != true { super.keyDown(with: event) }
    }

    /// The popover of a correction is the key window, so the click that ends it is the first one in this window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        model?.transcriptCorrection?.popover != nil || super.acceptsFirstMouse(for: event)
    }
}
