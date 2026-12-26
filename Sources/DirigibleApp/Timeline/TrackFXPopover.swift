import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI

/// Shows the effects popover of a track while the `FX` button keeps this view in its background.
/// The popover is detachable (UI panel 4): a drag makes it a panel that stays open during play.
struct FXPopoverAnchor: NSViewRepresentable {
    let model: SessionWindow
    let track: TrackID
    let close: () -> Void

    func makeNSView(context: Context) -> FXPopoverAnchorView {
        FXPopoverAnchorView(model: model, track: track, close: close)
    }

    func updateNSView(_ view: FXPopoverAnchorView, context: Context) {}
}

final class FXPopoverAnchorView: NSView, NSPopoverDelegate {
    private let model: SessionWindow
    private let track: TrackID
    private let close: () -> Void
    private let popover: NSPopover
    private let host: FXPopoverController
    private(set) var keyMonitor: Any?
    /// The popover shows once for each anchor. After a close, the button removes this view.
    private var shown = false

    init(model: SessionWindow, track: TrackID, close: @escaping () -> Void) {
        (self.model, self.track, self.close, popover) = (model, track, close, NSPopover())
        host = FXPopoverController(model: model, track: track)
        super.init(frame: .zero)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FXPopoverAnchorView has no coder") }

    /// The SwiftUI layout gives this view its frame after it joins the window, so the popover shows
    /// on the next turn of the main actor. A row that goes away closes the popover and removes the key
    /// monitor at once: `popoverDidClose` comes later, and this view can be gone by then.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            removeKeyMonitor()
            if popover.isShown { popover.close() }
            return
        }
        Task { [weak self] in self?.show() }
    }

    private func show() {
        guard let window, !shown else { return }
        shown = true
        if let screen = window.screen {
            host.rootView.maxHeight = Self.cap(
                anchor: window.convertToScreen(convert(bounds, to: nil)), visible: screen.visibleFrame)
        }
        popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
        host.holdFocus(beside: window)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = host.view.window else { return event }
            return Self.panelKey(
                event, in: panel,
                attachedTo: Self.keyParent(window, of: panel, detached: popover.isDetached),
                play: { self.model.transport(.playStop) }, close: { self.popover.close() },
                dropDraft: { self.model.dropDetailsEdit(self.track) })
        }
    }

    /// `window`, the window of the `FX` button, while its keys are for the popover in `panel`; else nil.
    /// A detached panel stays a child of that window, which keeps the keys and has the focused control of
    /// the panel as its first responder. An attached popover leaves the keys of another popover.
    static func keyParent(_ window: NSWindow, of panel: NSWindow, detached: Bool) -> NSWindow? {
        let focus = (window.firstResponder as? NSView)?.window
        return focus === panel || (!detached && (focus == nil || focus === window)) ? window : nil
    }

    /// Does what a plain key does while the popover shows, and gives back a key that it does not use. A key
    /// counts only when it comes with `panel` or with `parent` (`keyParent`): the monitor sees the keys of
    /// each window, and a window that is not key keeps its first responder. A focused slider takes an arrow
    /// and a Shift-arrow, which is also a menu key. A field that edits keeps Space and Return; Esc calls
    /// `dropDraft` before the focus goes, gives the field its old value, and ends the edit. Else Space in
    /// the popover window plays and toggles no control (UI panel 4), and Esc closes the popover, which does
    /// not close at Esc by itself.
    static func panelKey(
        _ event: NSEvent, in panel: NSWindow, attachedTo parent: NSWindow?, play: () -> Void, close: () -> Void,
        dropDraft: () -> Void
    ) -> NSEvent? {
        let inPanel = event.window === panel
        guard inPanel || (parent != nil && event.window === parent) else { return event }
        if let slider = panel.firstResponder as? EffectSliderView, slider.step(with: event) { return nil }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
        let escape = event.keyCode == 53
        if let editor = panel.firstResponder as? NSText {
            guard escape else { return event }
            dropDraft()
            editedField(editor)?.abortEditing()
            if panel.firstResponder is NSText { panel.makeFirstResponder(nil) }
            return nil
        }
        if inPanel, event.charactersIgnoringModifiers == " " {
            if !event.isARepeat { play() }
            return nil
        }
        guard escape else { return event }
        close()
        return nil
    }

    /// The text field that `editor` edits: its delegate, or the text field that holds it.
    private static func editedField(_ editor: NSText) -> NSTextField? {
        if let field = editor.delegate as? NSTextField { return field }
        var view = editor.superview
        while let current = view, !(current is NSTextField) { view = current.superview }
        return view as? NSTextField
    }

    /// The largest height of the popover sections for a button at `anchor` in a screen whose visible
    /// frame is `visible`, both in screen points: the room on the side of the button with more room,
    /// less the arrow and the frame of the popover. NSPopover moves a content that does not fit under
    /// the button to another side of it.
    static func cap(anchor: NSRect, visible: NSRect) -> CGFloat {
        max(anchor.minY - visible.minY, visible.maxY - anchor.maxY) - 24
    }

    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }

    /// The close button of the detached panel sits over the top of the content.
    func popoverDidDetach(_ popover: NSPopover) {
        host.rootView.detached = true
        if let window { host.holdFocus(beside: window) }
    }

    /// The button forgets the popover on the next turn of the main actor, after AppKit ends the
    /// close, and only while its row is in the window: a row that goes away already removed this view.
    func popoverDidClose(_ notification: Notification) {
        removeKeyMonitor()
        Task { [weak self] in
            guard let self, window != nil else { return }
            close()
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// Routes Undo and Redo of the popover to the session, as `UndoRoutingWindow` does. `NSWindow` answers
/// `undo:` and `redo:` with its own `UndoManager`, so a focused control of the popover needs a responder
/// before the popover window.
final class FXPopoverController: NSHostingController<TrackFXPopover>, NSMenuItemValidation {
    private let model: SessionWindow
    private var focusObservation: NSKeyValueObservation?
    private var route: UndoRoute { UndoRoute(firstResponder: view.window?.firstResponder, model: model) }

    init(model: SessionWindow, track: TrackID) {
        self.model = model
        super.init(rootView: TrackFXPopover(model: model, track: track))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FXPopoverController has no coder") }

    /// Keeps this controller on the responder chain of the popover window. The end of a field edit and a
    /// focused slider that goes away make that window its own first responder: the content then takes the
    /// focus, except while a view of `session`, the window of the `FX` button, has it.
    func holdFocus(beside session: NSWindow) {
        focusObservation = view.window?.observe(\.firstResponder) { [weak self, weak session] _, _ in
            MainActor.assumeIsolated { self?.takeLostFocus(beside: session) }
        }
    }

    /// Acts on the next turn of the main actor, after AppKit and SwiftUI end their own focus change.
    private func takeLostFocus(beside session: NSWindow?) {
        Task { [weak self, weak session] in
            guard let self, let panel = view.window, panel.firstResponder === panel,
                (session?.firstResponder as? NSView)?.window !== session
            else { return }
            panel.makeFirstResponder(view)
        }
    }

    @objc func undo(_ sender: Any?) { route.undo() }
    @objc func redo(_ sender: Any?) { route.redo() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { route.validate(menuItem) ?? true }
}

/// The effects popover of a track (UI panel 5): the track name and the switch of the whole chain,
/// then the Match, EQ, De-ess, Noise Gate, and Compressor sections, in signal order. The sections
/// scroll, and the name and the switch stay above them. An unused effect opens folded.
struct TrackFXPopover: View {
    let model: SessionWindow
    let track: TrackID
    var detached = false
    /// The sections scroll in a height of at most this (`FXPopoverAnchorView.cap`).
    var maxHeight: CGFloat
    @State private var folds: EffectFolds

    init(model: SessionWindow, track: TrackID, maxHeight: CGFloat = .infinity) {
        (self.model, self.track, self.maxHeight) = (model, track, maxHeight)
        let used = model.studio?.session.track(track).map(TrackEffect.used(on:)) ?? []
        _folds = State(initialValue: EffectFolds(used: used))
    }

    var body: some View {
        if let session = model.studio?.session, let current = session.track(track) {
            VStack(spacing: 0) {
                header(current, state: FXState(current, sampleRate: session.sampleRate))
                    .padding(EdgeInsets(top: detached ? 24 : 12, leading: 12, bottom: 10, trailing: 12))
                Divider().padding(.horizontal, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        MatchSection(model: model, track: current, folds: $folds)
                        Divider()
                        EQSection(model: model, session: session, track: current, folds: $folds)
                        Divider()
                        DeEssSection(model: model, track: current, sampleRate: session.sampleRate, folds: $folds)
                        Divider()
                        NoiseGateSection(model: model, track: current, folds: $folds)
                        Divider()
                        CompressorSection(model: model, track: current, folds: $folds)
                    }
                    .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: 320)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: TrackEffect.used(on: current)) { old, new in folds.sessionChanged(from: old, to: new) }
        }
    }

    private func header(_ current: Track, state: FXState) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: current.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Toggle(isOn: chain(current, state: state)) { Text(L10n.trackFXChain.key) }
                .toggleStyle(PowerToggleStyle())
                .help(Text(L10n.trackFXHelpOption.key))
                .disabled(!model.canBypassFX(current.id))
        }
    }

    private func chain(_ current: Track, state: FXState) -> Binding<Bool> {
        Binding(get: { state == .on }, set: { _ in model.toggleFXBypass(current.id) })
    }
}
