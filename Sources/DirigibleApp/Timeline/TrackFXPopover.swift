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
    private let host: NSHostingController<TrackFXPopover>
    private(set) var keyMonitor: Any?
    /// The popover shows once for each anchor. After a close, the button removes this view.
    private var shown = false

    init(model: SessionWindow, track: TrackID, close: @escaping () -> Void) {
        (self.model, self.track, self.close, popover) = (model, track, close, NSPopover())
        host = NSHostingController(rootView: TrackFXPopover(model: model, track: track))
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
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = host.view.window else { return event }
            return Self.panelKey(
                event, in: panel, attachedTo: popover.isDetached ? nil : window,
                play: { self.model.transport(.playStop) }, close: { self.popover.close() },
                dropDraft: { self.model.dropDetailsEdit(self.track) })
        }
    }

    /// Does what a plain key does while the popover shows, and gives back a key that it does not use.
    /// A field that edits keeps Space and Return; Esc calls `dropDraft` before the focus goes, gives
    /// the field its old value, and ends the edit. Its keys come with `parent`, the window of the `FX`
    /// button, while attached, so no event window is read. Else Space in the popover window plays and
    /// toggles no control (UI panel 4), and Esc closes the popover, which does not close at Esc by
    /// itself, also from `parent` while attached.
    static func panelKey(
        _ event: NSEvent, in panel: NSWindow, attachedTo parent: NSWindow?, play: () -> Void, close: () -> Void,
        dropDraft: () -> Void
    ) -> NSEvent? {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
        let escape = event.keyCode == 53
        if let editor = panel.firstResponder as? NSText {
            guard escape else { return event }
            dropDraft()
            editedField(editor)?.abortEditing()
            if panel.firstResponder is NSText { panel.makeFirstResponder(nil) }
            return nil
        }
        let inPanel = event.window === panel
        if inPanel, event.charactersIgnoringModifiers == " " {
            if !event.isARepeat { play() }
            return nil
        }
        guard escape, inPanel || (parent != nil && event.window === parent) else { return event }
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
    func popoverDidDetach(_ popover: NSPopover) { host.rootView.detached = true }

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

/// The effects popover of a track (UI panel 5): the track name and the switch of the whole chain,
/// then the Match, EQ, De-ess, Noise Gate, and Compressor sections, in signal order.
struct TrackFXPopover: View {
    let model: SessionWindow
    let track: TrackID
    var detached = false
    /// The sections scroll in a height of at most this (`FXPopoverAnchorView.cap`).
    var maxHeight: CGFloat = .infinity

    var body: some View {
        if let session = model.studio?.session, let current = session.track(track) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    header(current, state: FXState(current, sampleRate: session.sampleRate))
                    Divider()
                    MatchSection(model: model, track: current)
                    Divider()
                    EQSection(model: model, session: session, track: current)
                    Divider()
                    DeEssSection(model: model, track: current, sampleRate: session.sampleRate)
                    Divider()
                    NoiseGateSection(model: model, track: current)
                    Divider()
                    CompressorSection(model: model, track: current)
                }
                .padding(12)
                .padding(.top, detached ? 12 : 0)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 320)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ current: Track, state: FXState) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: current.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Toggle(isOn: chain(current, state: state)) { Text(L10n.trackFXChain.key) }
                .toggleStyle(PowerToggleStyle())
                .help(Text(L10n.trackFXHelpOption.key))
                .disabled(state == .off || !model.canChangeEQ(current.id))
        }
    }

    private func chain(_ current: Track, state: FXState) -> Binding<Bool> {
        Binding(get: { state == .on }, set: { _ in model.toggleFXBypass(current.id) })
    }
}

/// The power switch of a stage or of the chain: the power symbol, in the accent color when on.
/// VoiceOver reads it as a switch with its label.
struct PowerToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Image(systemName: "power").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(configuration.isOn ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The EQ section (decision 0083 D7): the power switch, the preset pop-up, the curve, the low cut,
/// the three gain sliders, and the Details. A take turns the controls off.
struct EQSection: View {
    let model: SessionWindow
    let session: Session
    let track: Track
    /// The value of a slider drag: the curve follows it before the mouse-up edit.
    @State private var draft: TrackEQ?
    @State private var details = false

    private var eq: TrackEQ { draft ?? track.eq }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            EQCurveView(curve: EQCurve(track: drawn, sampleRate: session.sampleRate))
            Toggle(isOn: highPass) { Text(L10n.trackEQHighPass.key) }.toggleStyle(.checkbox)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                ForEach(EQBand.allCases, id: \.self) { band in gainRow(band) }
            }
            DisclosureGroup(isExpanded: $details) {
                EQDetails(model: model, track: track)
            } label: {
                Text(L10n.episodeDetails.key)
            }
        }
        .disabled(!model.canChangeEQ(track.id))
    }

    /// The track with the drag value, for the curve.
    private var drawn: Track {
        guard let draft else { return track }
        var copy = session
        try? copy.setEQ([track.id: draft])
        return copy.track(track.id) ?? track
    }

    private var header: some View {
        HStack(spacing: 8) {
            Toggle(isOn: playing) { Text(L10n.trackEQTitle.key) }
                .toggleStyle(PowerToggleStyle())
                .disabled(track.eq == .flat)
            Text(L10n.trackEQTitle.key).font(.headline)
            Spacer(minLength: 0)
            Picker(selection: preset) {
                ForEach(TrackEQ.Preset.allCases, id: \.self) { item in
                    Text(verbatim: L10n.eqPreset(item)).tag(TrackEQ.Preset?.some(item))
                }
                if track.eq.preset == nil { Text(L10n.trackEQPresetCustom.key).tag(TrackEQ.Preset?.none) }
            } label: {
                Text(L10n.trackEQPreset.key)
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func gainRow(_ band: EQBand) -> some View {
        let gain = eq.gain(of: band)
        return GridRow {
            Text(verbatim: L10n.eqBand(band))
            EQGainSlider(model: model, track: track, band: band, draft: $draft)
            // The font of the Match Amount readout (`MatchAmountView`), so the readouts make one column.
            Text(verbatim: L10n.eqGain(gain)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private var playing: Binding<Bool> {
        Binding(
            get: { track.eq.plays },
            set: { model.setEQBypassed(!$0, track: track.id) })
    }

    private var highPass: Binding<Bool> {
        Binding(get: { track.eq.highPass != nil }, set: { model.setHighPass($0, track: track.id) })
    }

    private var preset: Binding<TrackEQ.Preset?> {
        Binding(
            get: { track.eq.preset },
            set: { choice in if let choice { model.applyEQPreset(choice, track: track.id) } })
    }
}

/// A gain slider of the EQ section: -12.0 to +12.0 dB in steps of 0.1 dB. A drag plays each step
/// with no edit, and the mouse-up makes one edit, as the match Amount slider. A key or VoiceOver
/// step is one edit. The start of a drag and a step end the Details edit first (`endDetailsEdit`).
struct EQGainSlider: View {
    let model: SessionWindow
    let track: Track
    let band: EQBand
    @Binding var draft: TrackEQ?
    @State private var dragging = false

    var body: some View {
        let eq = draft ?? track.eq
        Slider(value: value, in: -12...12) { editing in
            dragging = editing
            if editing { model.endDetailsEdit(track.id) }
            guard !editing, let draft else { return }
            self.draft = nil
            model.commitEQ(draft, track: track.id)
        }
        .controlSize(.small)
        .accessibilityLabel(Text(verbatim: L10n.eqLabel(.trackEQGainLabel, L10n.eqBand(band))))
        .accessibilityValue(Text(verbatim: L10n.eqGain(eq.gain(of: band))))
    }

    private var value: Binding<Double> {
        Binding(
            get: { (draft ?? track.eq).gain(of: band).decibels },
            set: { decibels in
                if !dragging { model.endDetailsEdit(track.id) }
                // The session EQ has the typed Details value before `track` gets it.
                let old = draft ?? model.studio?.session.track(track.id)?.eq ?? track.eq
                let new = old.setting(TrackEQ.Gain.slider(decibels), of: band)
                guard new != old else { return }
                if dragging {
                    draft = new
                    model.previewEQ(new, track: track.id)
                } else {
                    model.setEQ(new, track: track.id)
                }
            })
    }
}
