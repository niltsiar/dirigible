import AppKit
import DirigibleCore
import DirigibleTimeline
import SwiftUI

extension TranscriptText {
    /// The text range from the first to the last of `units`.
    func range(of units: Range<Int>) -> Range<Int> {
        self.units[units.lowerBound].text.lowerBound..<self.units[units.upperBound - 1].text.upperBound
    }
}

/// The matches of the search in the pane (decision 0023).
extension TranscriptTextView {
    /// The selection in the text of the value. Text of the notices counts as the start.
    var selectedText: Range<Int> {
        let selected = selectedRange()
        return max(0, selected.location - noticeLength)..<max(0, NSMaxRange(selected) - noticeLength)
    }

    /// Selects `units` as a drag over them does, and scrolls to them when their start is not in view.
    func pick(_ units: Range<Int>) {
        guard let range = shown?.text.range(of: units) else { return }
        picking = true
        setSelectedRange(NSRange(location: noticeLength + range.lowerBound, length: range.count))
        picking = false
        guard let start = segmentFrames(of: range).first, !visibleRect.contains(start) else { return }
        scrollToThird(range)
    }

    /// The first and the last word of a selection, or the word at or after a caret, and its start.
    struct Spot {
        let first: WordOccurrence
        let last: WordOccurrence
        let start: Frames
        /// The tracks of the selected words, or none for a caret.
        let tracks: Set<TrackID>
    }

    /// Where the selection is, for `restore` in the next text. Nil after the last word.
    func spot() -> Spot? {
        guard let units = shown?.text.units, let found = shown?.text.unitIndexes(touching: selectedText),
            found.lowerBound < units.count
        else { return nil }
        let (first, last) = (units[found.lowerBound], units[max(found.lowerBound, found.upperBound - 1)])
        return Spot(
            first: first.occurrence, last: last.occurrence, start: first.frames.lowerBound,
            tracks: Set(units[found].map(\.track)))
    }

    /// Selects the words of `spot` in a new text while they still have the timeline range: a selection of words
    /// that moved would show other words than Cut takes. It selects no word of a track that had none selected. Else it
    /// puts the caret at the first word, or at the word that took its time. So a step of the search starts at the same
    /// place after an edit.
    func restore(_ spot: Spot) {
        guard let text = shown?.text, !text.units.isEmpty else { return }
        let first = text.units.firstIndex { $0.occurrence == spot.first }
        if !spot.tracks.isEmpty, let first,
            let last = text.units[first...].firstIndex(where: { $0.occurrence == spot.last }),
            text.units[first...last].allSatisfy({ spot.tracks.contains($0.track) })
        {
            let range = text.range(of: first..<(last + 1))
            let (marks, frames) = (model?.timeline.selection.marks, text.frames(inText: range))
            if let frames, marks?.inPoint == frames.lowerBound, marks?.outPoint == frames.upperBound {
                return place(NSRange(location: noticeLength + range.lowerBound, length: range.count))
            }
        }
        let caret = first ?? text.units.firstIndex { $0.frames.lowerBound >= spot.start }
        let location = caret.map { text.units[$0].text.lowerBound } ?? text.string.utf16.count
        place(NSRange(location: noticeLength + location, length: 0))
    }

    /// Sets the selection and writes no timeline range.
    private func place(_ range: NSRange) {
        selfSelecting = true
        setSelectedRange(range)
        selfSelecting = false
    }
}

extension SessionWindow {
    /// True with the focus in the text of the Transcript tab or in its find field.
    var transcriptHasFocus: Bool { window?.firstResponder is TranscriptTextView || transcriptFind.fieldHasFocus }
}

/// The row over the text: the find field, the count, and the two steps.
struct TranscriptFindRow: View {
    let model: SessionWindow

    var body: some View {
        HStack(spacing: 6) {
            TranscriptFindField(model: model)
            if let text = model.transcriptFind.placeText {
                Text(verbatim: text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .accessibilityIdentifier("transcript.find.count")
            }
            button("chevron.up", .menuEditFindPrevious, MenuKeys.findPrevious, .previous)
            button("chevron.down", .menuEditFindNext, MenuKeys.findNext, .next)
        }
        .controlSize(.small)
    }

    private func button(_ symbol: String, _ title: L10n, _ key: KeyboardShortcut, _ step: TranscriptFind.Step)
        -> some View
    {
        Button {
            model.stepFind(step)
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless).disabled(!model.canStepFind).accessibilityLabel(Text(title.key))
        .help(Text(verbatim: L10n.toolbarTooltip.format(title.text, keyText(key))))
    }
}

private struct TranscriptFindField: NSViewRepresentable {
    let model: SessionWindow

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> TranscriptSearchField {
        let field = TranscriptSearchField()
        field.model = model
        field.stringValue = model.transcriptFind.query
        field.placeholderString = L10n.transcriptFindLabel.text
        field.setAccessibilityLabel(L10n.transcriptFindLabel.text)
        field.setAccessibilityIdentifier("transcript.find")
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        // The round button of the field empties it with its action, and gives no change of a text edit.
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        model.transcriptFind.field = field
        return field
    }

    func updateNSView(_ field: TranscriptSearchField, context: Context) {}

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        weak var model: SessionWindow?

        init(model: SessionWindow) { self.model = model }

        @objc func changed(_ field: NSSearchField) { model?.typeFind(field.stringValue) }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSSearchField { changed(field) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): model?.stepFind(.next)
            case #selector(NSResponder.cancelOperation(_:)): model?.leaveFind()
            default: return false
            }
            return true
        }
    }
}

/// A pane that Find in Transcript just showed has its field now: it takes the focus.
final class TranscriptSearchField: NSSearchField {
    weak var model: SessionWindow?

    override class var cellClass: AnyClass? {
        get { TranscriptSearchCell.self }
        set {}
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, model?.transcriptFind.focusRequest == true { model?.focusFind() }
    }
}

private final class TranscriptSearchCell: NSSearchFieldCell {
    private lazy var editor: TranscriptFindEditor = {
        let editor = TranscriptFindEditor()
        editor.isFieldEditor = true
        editor.allowsUndo = true
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.model = (controlView as? TranscriptSearchField)?.model
        return editor
    }
}

/// The field editor of the find field. Shift-Return and Return give one text command, so the key tells them apart.
private final class TranscriptFindEditor: NSTextView {
    weak var model: SessionWindow?

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 36 || event.keyCode == 76, event.modifierFlags.contains(.shift), !hasMarkedText() else {
            return super.keyDown(with: event)
        }
        model?.stepFind(.previous)
    }
}
