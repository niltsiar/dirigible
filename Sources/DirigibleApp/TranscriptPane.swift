import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import SwiftUI

/// The text of the Transcript tab (decision 0023): selectable, with no typing in it, TextKit 2 only. Every key
/// with a menu item does what it does with the focus in the lanes, except Shift-Left and Shift-Right
/// (they move the end of the selection), Command-F (the find field), and Return (it seeks in a header or in the label
/// of a reply, and corrects words).
final class TranscriptTextView: NSTextView {
    nonisolated static var headerFont: NSFont { NSFont.systemFont(ofSize: 11, weight: .semibold) }
    nonisolated static var bodyFont: NSFont { NSFont.systemFont(ofSize: NSFont.systemFontSize) }

    /// What the storage shows: the text value and the lines of the transcripts that did not load.
    struct Shown: Equatable, Sendable {
        let text: TranscriptText
        let notices: [String]
        var noticeLength: Int { notices.reduce(0) { $0 + $1.utf16.count + 1 } }
    }

    weak var model: SessionWindow?
    private(set) var shown: Shown?
    /// The shown text, only while it is of the current session revision. After an edit and before
    /// the apply of the rebuild it is nil, so the pane writes no range and no seek from old text.
    var currentText: TranscriptText? {
        guard let revision = model?.studio?.sessionRevision, revision == shownRevision else { return nil }
        return shown?.text
    }
    /// The session revision of `shown`. The pane builds again only when it changes.
    private(set) var builtRevision: Int?
    /// The revision of the last applied build: equal to `builtRevision` when no build is pending.
    private(set) var shownRevision: Int?
    /// The builds and the storage replacements, for the tests (P4b).
    private(set) var builds = 0
    private(set) var replacements = 0
    private var focusPending = false
    private var queue = TranscriptBuilds()
    /// The observers that the pane added while it shows in a window.
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// The first apply of a pane puts the scroll position of the last pane back (P4).
    var scrollRestored = false
    /// The underline layers of the current units (P4): one for each line fragment of a unit.
    private(set) var underlines: [CALayer] = []
    private var spareUnderlines: [CALayer] = []
    /// The text ranges of the marked units, in the text of the value.
    private(set) var marked: [Range<Int>] = []
    private var markedFrame: Frames?
    /// The text range of the unit that the user clicked last, in the text of the value.
    var clicked: Range<Int>?
    /// True with Increase Contrast: the underline is 3 pt (P4).
    var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
        didSet { if increaseContrast != oldValue { styleUnderlines() } }
    }
    /// The focus came before the build of its revision: the apply puts the insertion point.
    private var caretPending = false
    /// The pasteboard of the text of Copy and Cut (P16). A test sets its own.
    var pasteboard = NSPasteboard.general
    /// The word count of the last key move, as VoiceOver says it (P7).
    var announced: Int?
    /// The timeline selection that the pane wrote last, and the one that it shows (P9).
    var wrote: Selection?
    var shownSelection: Selection?
    /// The text ranges that carry the tint now, in the text of the value.
    var tinted: [Range<Int>] = []
    /// The text ranges that carry the find color now, in the text of the value.
    var matchMarks: [Range<Int>] = []
    /// The colors that AppKit gives to a selection.
    static let plainSelection = NSTextView().selectedTextAttributes
    /// True while the pane sets its own selection: it writes no timeline selection then.
    var selfSelecting = false
    /// True while the pane selects a match or the words of a correction, so VoiceOver does not read the row for it.
    var picking = false
    /// The number of the counts of the other words that Cut removes, for the tests.
    var lostCounts = 0
    /// The unit boundaries of the last key move and the selection that it made (P8).
    var moveEnds: (anchor: Int, active: Int, range: NSRange)?
    /// The words of the last correction, until the text that shows them comes.
    var corrected: (old: Set<WordID>, new: [WordOccurrence])?
    /// Correct Words came before the text of the session: the apply runs it.
    var correctPending = false

    /// Builds the text for `session` off the main actor when `revision` is new (P13), then applies
    /// it. The queue lets one build run at a time.
    func update(session: Session, revision: Int) {
        guard revision != (queue.waitingRevision ?? builtRevision) else { return }
        let notices = session.transcriptsNotLoaded.map { L10n.transcriptNotLoaded.format($0.id.number, $0.name) }
        if let request = queue.submit(.init(session: session, notices: notices, revision: revision)) {
            start(request)
        }
    }

    private func start(_ request: TranscriptBuilds.Request) {
        let began = begin(revision: request.revision)
        assert(began, "the queue starts a build only for a revision that is not the built one")
        Task { [weak self, shown, shownRevision] in
            let built = await Self.build(
                request.session, notices: request.notices, revision: request.revision,
                over: shownRevision.flatMap { revision in shown.map { (revision, $0) } })
            self?.finish(built)
        }
    }

    /// Ends a build. With a newer revision waiting, the result is stale: drop it and build the
    /// newer revision. Else apply it.
    private func finish(_ built: Built) {
        if let next = queue.finish(revision: built.revision) {
            return start(next)
        }
        apply(built)
    }

    /// Counts a build for a new `revision`. False when the revision is the built one.
    func begin(revision: Int) -> Bool {
        guard builtRevision != revision else { return false }
        builtRevision = revision
        builds += 1
        return true
    }

    /// With `old`, what the pane shows now, the value has the part that differs from it.
    @concurrent nonisolated static func build(
        _ session: Session, notices: [String], revision: Int, over old: (revision: Int, shown: Shown)? = nil
    ) async -> sending Built {
        let shown = Shown(text: TranscriptText(session: session), notices: notices)
        let change = old.flatMap { old in Change(from: old.shown, to: shown).map { (old.revision, $0) } }
        let hasOthers = Set(shown.text.units.map(\.track)).count > 1
        return Built(
            revision: revision, shown: shown, attributed: attributed(shown), change: change, hasOthers: hasOthers)
    }

    /// Shows `built` only when its revision is still the built one and its value differs from the
    /// shown value. An older build is dropped.
    func apply(_ built: Built) {
        guard built.revision == builtRevision else { return }
        let change = built.change.flatMap { $0.revision == shownRevision ? $0.change : nil }
        shownRevision = built.revision
        if let lost = model?.transcriptLost, lost.isShown != built.hasOthers { lost.isShown = built.hasOthers }
        defer {
            if caretPending { placeCaret() }
            correctionApplied()
            countLost()
        }
        guard built.shown != shown, let storage = textStorage else {
            model?.findTextApplied(changed: false)
            return
        }
        let spot = spot()
        shown = built.shown
        model?.findTextApplied(changed: true)
        replacements += 1
        // A replace in a storage that holds text inserts each attribute run apart (290 ms at 27 000
        // units, P13); an insert into an empty storage takes 7 ms. So only a short change goes in alone.
        selfSelecting = true
        storage.beginEditing()
        if let change {
            storage.replaceCharacters(in: change.old, with: built.attributed.attributedSubstring(from: change.new))
        } else {
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "")
            storage.append(built.attributed)
        }
        storage.endEditing()
        selfSelecting = false
        wrote = nil
        moveEnds = nil
        tint(replaced: true)
        if let frame = markedFrame { marked = built.shown.text.units(at: frame).map(\.text) }
        placeUnderlines()
        restoreScroll()
        if let spot { restore(spot) }
    }

    nonisolated private static func attributed(_ shown: Shown) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for notice in shown.notices {
            out.append(
                NSAttributedString(
                    string: notice + "\n",
                    attributes: [.font: bodyFont, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        let text = shown.text
        let body = NSMutableAttributedString(
            string: text.string, attributes: [.font: bodyFont, .foregroundColor: NSColor.labelColor])
        let header = NSMutableParagraphStyle()
        header.lineBreakMode = .byTruncatingMiddle
        header.paragraphSpacing = 2
        header.paragraphSpacingBefore = 8
        for item in text.headers {
            // The paragraph style covers the line break of the header paragraph.
            let paragraph = NSRange(location: item.range.lowerBound, length: item.range.count + 1)
            body.addAttributes(
                [.font: headerFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: header],
                range: paragraph)
        }
        let reply = NSMutableParagraphStyle()
        (reply.firstLineHeadIndent, reply.headIndent) = (16, 16)
        for item in text.backchannels {
            let paragraph = NSRange(location: item.line.lowerBound, length: item.line.count + 1)
            body.addAttribute(.paragraphStyle, value: reply, range: paragraph)
            body.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(item.label))
        }
        out.append(body)
        return out
    }

    /// The text location of the notices, which come before the text of the value.
    var noticeLength: Int { shown?.noticeLength ?? 0 }

    /// Takes the focus, and puts the insertion point at the first unit of the paragraph of the
    /// playhead (P1). With no unit, the insertion point stays. Waits for the window if there is none.
    func takeFocus() {
        guard let window else {
            focusPending = true
            return
        }
        focusPending = false
        window.makeFirstResponder(self)
        placeCaret()
        model?.transcriptFollow.focusRequest = false
    }

    /// Puts the insertion point at the first unit of the paragraph of the playhead, or waits for
    /// the apply while a build is pending.
    private func placeCaret() {
        caretPending = shownRevision != builtRevision
        guard !caretPending else { return }
        if let frame = model?.studio?.playhead, let start = shown?.text.paragraphStart(at: frame) {
            setSelectedRange(NSRange(location: noticeLength + start, length: 0))
        }
    }

    // MARK: The current unit (P4)

    /// Marks the units that hold `frame` with an underline under each line fragment. A tick with
    /// the same units changes nothing; a tick with other units moves layer frames, never the text. The follow leaves
    /// a clicked unit in its place while it is in view, so the second click of a double-click hits it.
    func highlight(frame: Frames) {
        markedFrame = frame
        let ranges = shown?.text.units(at: frame).map(\.text) ?? []
        guard ranges != marked else { return }
        marked = ranges
        placeUnderlines()
        if let clicked, ranges.contains(clicked), segmentFrames(of: clicked).contains(where: visibleRect.intersects) {
            return
        }
        if model?.transcriptFollow.isOn == true { scrollToCurrent() }
    }

    private func placeUnderlines() {
        let frames = marked.flatMap { segmentFrames(of: $0) }
        while underlines.count > frames.count { spareUnderlines.append(underlines.removeLast()) }
        while underlines.count < frames.count {
            let layer = spareUnderlines.popLast() ?? Self.underlineLayer()
            underlines.append(layer)
        }
        for (layer, segment) in zip(underlines, frames) {
            layer.frame = CGRect(x: segment.minX, y: segment.maxY + 1, width: segment.width, height: underlineWidth)
            if layer.superlayer == nil { self.layer?.addSublayer(layer) }
        }
        for layer in spareUnderlines { layer.removeFromSuperlayer() }
        styleUnderlines()
    }

    private var underlineWidth: Double { increaseContrast ? 3 : 2 }

    /// Sets the color and the width again. The color is the core of the playhead of the lanes.
    private func styleUnderlines() {
        let color = PlayheadColors(appearance: effectiveAppearance, taking: false).core
        for layer in underlines {
            layer.backgroundColor = color
            layer.cornerRadius = underlineWidth / 2
            layer.frame.size.height = underlineWidth
        }
    }

    private static func underlineLayer() -> CALayer {
        let layer = CALayer()
        layer.actions = [
            "position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(),
        ]
        return layer
    }

    /// The line fragments of the text range `range` of the value, in the coordinates of the view.
    func segmentFrames(of range: Range<Int>) -> [CGRect] {
        textRange(of: range).map { segmentFrames(of: $0) } ?? []
    }

    /// The line fragments of `span`, in the coordinates of the view.
    func segmentFrames(of span: NSTextRange) -> [CGRect] {
        var found: [CGRect] = []
        textLayoutManager?.enumerateTextSegments(in: span, type: .standard, options: []) { _, frame, _, _ in
            found.append(frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
            return true
        }
        return found
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        styleUnderlines()
    }

    private func displayOptionsChanged() {
        increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        styleUnderlines()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if !marked.isEmpty { placeUnderlines() }
    }

    /// The scroll view with the text view of the pane, as the Transcript tab shows it.
    static func scrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let text = TranscriptTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(L10n.inspectorTabTranscript.text)
        scroll.documentView = text
        return scroll
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            model?.transcriptFollow.scrollOrigin = scrollOrigin
            model?.transcriptCorrection?.hidePopover()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        guard window != nil else { return }
        observe(NotificationCenter.default, NSColor.systemColorsDidChangeNotification) { $0.displayOptionsChanged() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) {
            $0.displayOptionsChanged()
        }
        observe(NotificationCenter.default, NSScrollView.willStartLiveScrollNotification, enclosingScrollView) {
            $0.userScrolled()
        }
        if focusPending { Task { @MainActor [weak self] in self?.takeFocus() } }
    }

    /// Adds an observer that runs `action` on the main queue while the pane lives, and keeps its
    /// token, so a window change removes this observer and no other.
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, _ object: AnyObject? = nil,
        _ action: @escaping @MainActor (TranscriptTextView) -> Void
    ) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }

    // The Edit items send their selector to the first responder (probes E2, E3), so a read-only
    // text view runs the window command (P14, P10). Copy and Cut are in TranscriptPane+Selection.
    override func selectAll(_ sender: Any?) { model?.run(.selectAll) }
    override func paste(_ sender: Any?) { model?.run(.paste) }
    override func delete(_ sender: Any?) { model?.run(.deleteCloseGap) }
}
