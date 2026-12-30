import AppKit
import DirigibleAudio
import DirigibleCore

/// The words that a user corrects in the Transcript tab, and the typed text (decision 0023). The window owns it and
/// the popover only shows it, so typed text stays when the pane goes while the session is busy.
@MainActor final class TranscriptCorrection {
    let track: TrackID
    let occurrences: [WordOccurrence]
    /// The text of each word when the correction started.
    let texts: [String]
    private(set) var text: String
    /// Why the last Return changed nothing, until the next letter.
    fileprivate(set) var refusal: String?
    private(set) var popover: CorrectionPopover?

    init(track: TrackID, occurrences: [WordOccurrence], texts: [String]) {
        (self.track, self.occurrences, self.texts) = (track, occurrences, texts)
        text = texts.joined(separator: " ")
    }

    var isChanged: Bool { text != texts.joined(separator: " ") }
    /// With no text, Return removes the words.
    var isRemoval: Bool { text.allSatisfy(\.isWhitespace) }
    /// The line under the field.
    var note: String { refusal ?? (isRemoval ? L10n.transcriptCorrectRemoves : L10n.transcriptCorrectHelp).text }

    func type(_ typed: String) {
        guard typed != text else { return }
        (text, refusal) = (typed, nil)
    }

    func showPopover(at rect: NSRect, of pane: TranscriptTextView, _ model: SessionWindow) {
        let popover = popover ?? CorrectionPopover(model: model, correction: self)
        self.popover = popover
        popover.show(at: rect, of: pane)
    }

    func hidePopover() {
        popover?.close()
        popover = nil
    }

    fileprivate func refuse(_ line: String) {
        refusal = line
        popover?.showNote()
    }
}

extension SessionWindow {
    /// The state of Correct Words: words of one track in the text, and a session that takes an edit.
    var canCorrectWords: Bool {
        canEdit && showsInspector && inspectorTab == .transcript && transcriptFollow.canCorrect
    }

    /// Return in the text, Edit > Correct Words, and its item in the menu of the text: opens the popover at the
    /// selected words, or at the word at the text cursor. An archived session unarchives first.
    func correctWords() {
        guard canEdit, let studio, let pane = transcriptFollow.pane else { return beep() }
        if studio.isArchived { return unarchiveFirst { [weak self] in self?.correctWords() } }
        if transcriptCorrection != nil { return focusCorrection() }
        guard let text = pane.currentText else {
            pane.correctPending = true
            return
        }
        guard let units = pane.correctionUnits() else { return beep() }
        let (track, occurrences) = (text.units[units.lowerBound].track, text.units[units].map(\.occurrence))
        guard let texts = Self.texts(of: occurrences, on: track, in: studio.session) else { return beep() }
        pane.pick(units)
        transcriptCorrection = TranscriptCorrection(track: track, occurrences: occurrences, texts: texts)
        pane.showCorrection()
    }

    /// The texts of `occurrences`, or nil when one of them does not show.
    private static func texts(of occurrences: [WordOccurrence], on track: TrackID, in session: Session) -> [String]? {
        let words = Dictionary(
            session.words(on: [track]).map { ($0.occurrence, $0.text) }, uniquingKeysWith: { first, _ in first })
        let texts = occurrences.compactMap { words[$0] }
        return texts.count == occurrences.count ? texts : nil
    }

    /// Return in the popover: applies the text as one undo entry, and selects the new words. A refusal keeps the
    /// popover and the text, and the line under the field says why.
    func applyCorrection() {
        guard let correction = transcriptCorrection else { return }
        let revision = studio?.sessionRevision
        guard let words = apply(correction) else { return transcriptFind.announce(correction.note) }
        endCorrection()
        if studio?.sessionRevision != revision { transcriptFollow.pane?.corrected = words.map(\.occurrence) }
        focusTranscript()
        transcriptFind.announce(
            correction.isRemoval ? L10n.transcriptCorrectRemoved.text : words.map(\.text).joined(separator: " "))
    }

    /// Esc in the popover.
    func cancelCorrection() {
        endCorrection()
        focusTranscript()
    }

    /// Applies a changed text and closes the popover. An empty text changes no word, so it goes. A refused text stays,
    /// and a busy session takes no edit, so a changed text waits for the next call. `commitDrafts()` and `startTake` do
    /// not call it: a job or a take of an agent must not apply a half-typed text.
    func saveCorrection() {
        guard let correction = transcriptCorrection else { return }
        if correction.isChanged, !correction.isRemoval {
            guard idleStudio != nil, apply(correction) != nil else { return }
        }
        endCorrection()
    }

    /// A click applies only a text that the user sees. A refused text stays while the pane is away, and by then another
    /// edit can make it possible.
    func clickOutsideCorrection() {
        if transcriptCorrection?.popover != nil { saveCorrection() }
    }

    /// The rule of `holdsRefusedMarker()` for a refused correction: the Transcript tab shows with the focus in the
    /// popover. Archive Session, Close, and Quit call it. A busy session holds nothing, so Stop and Close and Stop and
    /// Quit always go on. Nor does a session with no transcript left, because no pane can show the popover.
    func holdsRefusedCorrection() -> Bool {
        let wasRefused = transcriptCorrection?.refusal != nil
        saveCorrection()
        guard transcriptCorrection != nil, idleStudio != nil, canFindInTranscript else { return false }
        if wasRefused { beep() }
        if openTranscriptTab() { focusCorrection() }
        return true
    }

    /// Shows the popover with the focus in its field. A pane that is not there yet does it when it has its text.
    private func focusCorrection() {
        transcriptFollow.pane?.showCorrection()
        transcriptCorrection?.popover?.focus()
    }

    /// The words that show in the place of the corrected ones, or nil after a refusal.
    private func apply(_ correction: TranscriptCorrection) -> [SpokenWord]? {
        guard let studio = idleStudio else {
            correction.refuse(L10n.errorCorrectBusy.text)
            return nil
        }
        do throws(StudioError) {
            return try studio.edit(ripple: false, name: .correctWords) { s throws(SessionError) in
                let text = try CorrectedText(correction.text)
                // Another edit can change the words while the popover is open.
                guard Self.texts(of: correction.occurrences, on: correction.track, in: s) == correction.texts else {
                    throw .unknownWord(correction.occurrences[0])
                }
                return try s.correctWords(correction.occurrences, to: text)
            }
        } catch .session(let error) {
            correction.refuse(L10n.correctionMessage(for: error))
        } catch {
            correction.refuse(L10n.message(for: error, session: studio.session))
        }
        return nil
    }

    private func endCorrection() {
        transcriptCorrection?.hidePopover()
        transcriptCorrection = nil
    }

    private func focusTranscript() {
        guard let window, let pane = transcriptFollow.pane, pane.window === window else { return }
        window.makeKey()
        window.makeFirstResponder(pane)
    }
}

/// The popover of a correction: the field, and one line under it. It stays open until the correction ends, because a
/// click outside can be refused.
@MainActor final class CorrectionPopover: NSObject, NSPopoverDelegate, NSTextViewDelegate {
    private weak var model: SessionWindow?
    private let correction: TranscriptCorrection
    private let popover = NSPopover()
    let editor = NSTextView(usingTextLayoutManager: false)
    private let note = NSTextField(wrappingLabelWithString: "")
    private let height: NSLayoutConstraint
    private static let width: CGFloat = 280
    private static let margin: CGFloat = 10
    private static let maximumLines: CGFloat = 6

    init(model: SessionWindow, correction: TranscriptCorrection) {
        (self.model, self.correction) = (model, correction)
        let scroll = NSScrollView()
        height = scroll.heightAnchor.constraint(equalToConstant: 0)
        super.init()
        editor.string = correction.text
        editor.font = TranscriptTextView.bodyFont
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.textContainerInset = NSSize(width: 2, height: 4)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = self
        editor.setAccessibilityLabel(L10n.transcriptCorrectLabel.text)
        editor.setAccessibilityIdentifier("transcript.correction")
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // The editor grows by what the scroll view grows, so it starts with the final width.
        scroll.frame.size = NSSize(width: Self.width, height: 100)
        editor.frame.size.width = scroll.contentSize.width
        scroll.documentView = editor
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.setAccessibilityIdentifier("transcript.correction.note")
        let stack = NSStackView(views: [scroll, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSViewController()
        content.view = NSView()
        content.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.view.topAnchor, constant: Self.margin),
            stack.bottomAnchor.constraint(equalTo: content.view.bottomAnchor, constant: -Self.margin),
            stack.leadingAnchor.constraint(equalTo: content.view.leadingAnchor, constant: Self.margin),
            stack.trailingAnchor.constraint(equalTo: content.view.trailingAnchor, constant: -Self.margin),
            height, scroll.widthAnchor.constraint(equalToConstant: Self.width),
            note.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        popover.contentViewController = content
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        fitHeight()
        showNote()
        editor.setSelectedRange(Self.selection(in: correction.text))
    }

    /// From the first letter or digit to the last one, so a typed word keeps the marks around the old one.
    private static func selection(in text: String) -> NSRange {
        let isWord = { (character: Character) in character.isLetter || character.isNumber }
        guard let first = text.firstIndex(where: isWord), let last = text.lastIndex(where: isWord) else {
            return NSRange(location: 0, length: text.utf16.count)
        }
        return NSRange(first...last, in: text)
    }

    /// Shows the popover at `rect` of `pane` with the focus in the field, or moves it there.
    func show(at rect: NSRect, of pane: TranscriptTextView) {
        guard !popover.isShown else {
            popover.positioningRect = rect
            return
        }
        // The text view is flipped, so its larger y is the edge under the words.
        popover.show(relativeTo: rect, of: pane, preferredEdge: .maxY)
        focus()
    }

    func focus() {
        editor.window?.makeKey()
        editor.window?.makeFirstResponder(editor)
    }

    func close() { popover.close() }

    func showNote() {
        note.stringValue = correction.note
        editor.setAccessibilityHelp(correction.note)
        fitPopover()
    }

    /// A popover grows with its content, but it does not shrink with it.
    private func fitPopover() {
        guard let content = popover.contentViewController?.view else { return }
        popover.contentSize = content.fittingSize
    }

    private func fitHeight() {
        guard let manager = editor.layoutManager, let container = editor.textContainer, let font = editor.font else {
            return
        }
        manager.ensureLayout(for: container)
        let line = manager.defaultLineHeight(for: font)
        let text = min(max(manager.usedRect(for: container).height, line), line * Self.maximumLines)
        height.constant = ceil(text) + editor.textContainerInset.height * 2 + 2
        fitPopover()
    }

    func textDidChange(_ notification: Notification) {
        correction.type(editor.string)
        fitHeight()
        showNote()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            // The Return that opened the popover can still be down.
            if NSApp.currentEvent?.isRepeatedKey != true { model?.applyCorrection() }
        case #selector(NSResponder.cancelOperation(_:)): model?.cancelCorrection()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    /// File > Close with the focus in the popover acts as a click outside.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        model?.saveCorrection()
        return false
    }
}

extension NSEvent {
    /// `isARepeat` raises an exception for an event that is no key press.
    fileprivate var isRepeatedKey: Bool { type == .keyDown && isARepeat }
}
