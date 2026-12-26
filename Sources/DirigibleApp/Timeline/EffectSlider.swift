import AppKit
import SwiftUI

/// What an `EffectSlider` asks its section to do. Each call reads the session value of the effect and
/// changes one value of it, so an edit of another value during a drag stays.
struct EffectSliderEdits {
    /// Plays a drag step, with no edit.
    let preview: (Int) -> Void
    /// Ends the preview and makes one edit. Gives the session revision of the edit; nil for no edit.
    let commit: (Int) -> Int?
    /// Sets the start value and keeps the power state. `joining` is the revision of the edit that the
    /// first click of a double-click made: the reset joins it, so the two clicks are one undo step.
    let reset: (_ joining: Int?) -> Void
}

/// The slider of one effect value of the popover (decision 0083 D7). A drag plays each step with no
/// edit, and the release makes one. An arrow key, a Shift-arrow, and a VoiceOver step are one edit
/// each. A double-click, an Option-click, and the VoiceOver action Reset set the start value.
struct EffectSlider: View {
    let scale: EffectScale
    /// The session value, or the start value for an effect that is not used.
    let value: Int
    /// The session holds a value for the effect. A reset of an effect that is not used does nothing.
    let used: Bool
    let plays: Bool
    /// A move turns the effect on.
    var moveTurnsOn = true
    let label: String
    /// The first line of the tooltip, before the line about the reset.
    var hint: String?
    /// The readout and the VoiceOver value.
    let text: (Int) -> String
    /// The VoiceOver value when it says more than the readout.
    var spokenText: ((Int) -> String)?
    let edits: EffectSliderEdits
    /// The value of a drag, for the readout and the curve; nil outside a drag.
    @Binding var drag: Int?
    @Environment(\.isEnabled) private var isEnabled

    /// The list of SwiftUI replaces the custom actions of a hosted control, so the action is here and
    /// not in `EffectSliderView`.
    var body: some View {
        EffectSliderControl(slider: self)
            // The cell draws the slider, so the system does not dim it during a take.
            .opacity(isEnabled ? 1 : 0.5)
            .background { PressStop().environment(\.isEnabled, true) }
            .accessibilityAction(named: Text(L10n.trackFXReset.key)) { if isEnabled { reset(joining: nil) } }
    }

    func reset(joining revision: Int?) {
        if revision != nil || used { edits.reset(revision) }
    }
}

private struct EffectSliderControl: NSViewRepresentable {
    let slider: EffectSlider

    func makeNSView(context: Context) -> EffectSliderView { EffectSliderView() }

    func updateNSView(_ view: EffectSliderView, context: Context) {
        view.update(slider, enabled: context.environment.isEnabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EffectSliderView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 120, height: EffectSliderView.height)
    }
}

/// Takes the press and the drag on a slider that is off, which SwiftUI gives to the view behind it: the
/// popover detaches at a drag that reaches it.
private struct PressStop: NSViewRepresentable {
    final class StopView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {}
    }

    func makeNSView(context: Context) -> StopView { StopView() }
    func updateNSView(_ view: StopView, context: Context) {}
}

/// The control of `EffectSlider`. Its value is a whole number of steps of the scale.
final class EffectSliderView: NSSlider {
    static let height: CGFloat = 18

    override class var cellClass: AnyClass? {
        get { EffectSliderCell.self }
        set {}
    }

    private var slider: EffectSlider?
    /// The value of the readout: the drag value, else the session value or the value of the last edit.
    private(set) var shown = 0 {
        didSet { if shown != oldValue { noteFocusRingMaskChanged() } }
    }
    /// The start and the last value, between `beginDrag` and `endDrag`.
    private var drag: (start: Int, value: Int)?
    /// The session revision and the time of the last mouse-up that made an edit.
    private var clickEdit: (revision: Int, time: TimeInterval)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: Self.height))
        controlSize = .small
        isContinuous = true
        target = self
        action = #selector(moved)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("EffectSliderView has no coder") }

    /// The state of the session. It writes a property only when it changed, so an equal update draws
    /// nothing. During a drag the knob keeps the drag value.
    func update(_ slider: EffectSlider, enabled: Bool) {
        self.slider = slider
        let (low, high) = (Double(slider.scale.range.lowerBound), Double(slider.scale.range.upperBound))
        if minValue != low { minValue = low }
        if maxValue != high { maxValue = high }
        let help = [slider.hint, L10n.trackFXSliderHelp.text].compactMap { $0 }.joined(separator: "\n")
        if toolTip != help { toolTip = help }
        if isEnabled != enabled { isEnabled = enabled }
        if drag == nil { show(slider.value) }
        showState()
    }

    private func show(_ value: Int) {
        guard let slider else { return }
        shown = value
        let position = Double(slider.scale.clamped(value))
        if doubleValue != position { doubleValue = position }
    }

    /// The accent shows for an effect that plays, and in a drag whose release turns the effect on.
    private func showState() {
        guard let slider, let cell = cell as? EffectSliderCell else { return }
        let moved = drag.map { $0.value != $0.start } ?? false
        let accent = slider.plays || (slider.moveTurnsOn && moved)
        guard cell.accent != accent || cell.neutral != slider.scale.neutral else { return }
        (cell.accent, cell.neutral) = (accent, slider.scale.neutral)
        needsDisplay = true
    }

    // MARK: Mouse

    /// `NSCell` tracks a press on the knob in a modal loop and returns at the mouse-up, so the drag is
    /// the call of `super.mouseDown`.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        if event.clickCount >= 2 || event.modifierFlags.contains(.option) {
            // The first click of a double-click off the knob moved the knob there and made an edit. The
            // time check stays: that click can be on another view, and the click count does not show it.
            let joins = event.clickCount >= 2
            let click = clickEdit.flatMap {
                joins && event.timestamp - $0.time < NSEvent.doubleClickInterval ? $0.revision : nil
            }
            clickEdit = nil
            slider?.reset(joining: click)
            return
        }
        beginDrag()
        defer { endDrag() }
        if onThumb(convert(event.locationInWindow, from: nil)) {
            super.mouseDown(with: event)
        } else {
            trackFromTrack(from: event)
        }
    }

    /// The press area is the system knob, which is wider than the drawn one.
    func onThumb(_ point: NSPoint) -> Bool {
        (cell as? NSSliderCell)?.knobRect(flipped: isFlipped).contains(point) ?? true
    }

    /// The travel of the knob center, which starts half a knob from each end.
    private var travel: (start: Double, length: Double) {
        let knob = Double((cell as? NSSliderCell)?.knobRect(flipped: isFlipped).width ?? 0)
        return (knob / 2, Double(bounds.width) - knob)
    }

    /// The value under the knob center at `x`, in the coordinates of the slider: the inverse of the
    /// knob placement of `NSSliderCell`.
    func amount(atX x: Double) -> Double {
        let fraction = min(1, max(0, (x - travel.start) / travel.length))
        return minValue + fraction * (maxValue - minValue)
    }

    /// A press off the knob moves the knob to the click and follows the drag. `NSSliderCell` does this
    /// with an animation that writes the click value about 0.5 s after the mouse-up, over a reset that
    /// a double-click makes in between, so the track is followed here, with no animation.
    private func trackFromTrack(from event: NSEvent) {
        var current = event
        while true {
            doubleValue = amount(atX: convert(current.locationInWindow, from: nil).x)
            follow(doubleValue)
            guard current.type != .leftMouseUp,
                let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp])
            else { return }
            current = next
        }
    }

    func beginDrag() { drag = (shown, shown) }

    /// One drag step. Within half a point of the start position the start value stays: a press on the
    /// knob can move the value a little.
    func follow(_ position: Double) {
        guard let slider, let drag else { return }
        let scale = slider.scale
        let points = abs(position - Double(scale.clamped(drag.start))) / (maxValue - minValue) * travel.length
        let value = points < 0.5 ? drag.start : scale.clamped(Int(position.rounded()))
        guard value != drag.value else { return }
        self.drag = (drag.start, value)
        shown = value
        slider.drag = value
        showState()
        slider.edits.preview(released(value, from: drag.start))
    }

    /// The release commits also at the start value, because the commit ends the preview. A commit that
    /// the studio refuses (a take start) shows the session value again.
    func endDrag() {
        guard let slider, let drag else { return }
        self.drag = nil
        let revision = slider.edits.commit(released(drag.value, from: drag.start))
        clickEdit = revision.map { ($0, ProcessInfo.processInfo.systemUptime) }
        slider.drag = nil
        show(revision == nil ? slider.value : drag.value)
        showState()
    }

    /// A drag at its start changes nothing, also when an agent changed the session value during it.
    private func released(_ value: Int, from start: Int) -> Int {
        value == start ? slider?.value ?? value : value
    }

    /// The action of the slider. Outside a drag it puts the knob back: each other change has its own edit.
    @objc private func moved() {
        if drag == nil { show(shown) } else { follow(doubleValue) }
    }

    /// The wheel scrolls the popover and never changes the value.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

    // MARK: Keyboard

    /// A click gives the slider the focus, also with Keyboard navigation off.
    override var acceptsFirstResponder: Bool { isEnabled }

    /// With Keyboard navigation off, neither Tab nor the open of the popover gives the slider the focus.
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && NSApp.isFullKeyboardAccessEnabled }

    override func keyDown(with event: NSEvent) {
        if !step(with: event) { super.keyDown(with: event) }
    }

    /// An arrow key and a Shift-arrow make one edit each. False for each other key, and for a slider
    /// that is off.
    func step(with event: NSEvent) -> Bool {
        guard let slider, isEnabled, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            return false
        }
        let size = event.modifierFlags.contains(.shift) ? slider.scale.shiftArrow : slider.scale.arrow
        switch event.specialKey {
        case .upArrow?, .rightArrow?: step(by: size)
        case .downArrow?, .leftArrow?: step(by: -size)
        default: return false
        }
        return true
    }

    /// One edit from the shown value, so a held key also steps before the next session update.
    private func step(by delta: Int) {
        guard let slider else { return }
        set(slider.scale.stepped(shown, by: delta))
    }

    private func set(_ value: Int) {
        if slider?.edits.commit(value) != nil { show(value) }
    }

    override var focusRingMaskBounds: NSRect { (cell as? EffectSliderCell)?.knobShape ?? bounds }

    override func drawFocusRingMask() { EffectSliderCell.fill(focusRingMaskBounds, .black) }

    // MARK: Accessibility

    override func accessibilityLabel() -> String? { slider?.label }

    override func accessibilityValueDescription() -> String? {
        slider.map { ($0.spokenText ?? $0.text)(shown) }
    }

    override func accessibilityPerformIncrement() -> Bool { spokenStep(1) }

    override func accessibilityPerformDecrement() -> Bool { spokenStep(-1) }

    private func spokenStep(_ direction: Int) -> Bool {
        guard let slider, isEnabled else { return false }
        step(by: direction * slider.scale.spoken)
        return true
    }

    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard let slider, isEnabled, let position = (accessibilityValue as? NSNumber)?.doubleValue,
            let value = Int(exactly: position.rounded())
        else { return }
        set(slider.scale.clamped(value))
    }
}

/// The drawing of `EffectSliderView`: the track, the tick of the neutral point, the fill from it, and a
/// knob narrow enough to leave a small gain in view. The system knob stays the press area and the
/// travel: this cell does not override `knobRect`. The colors resolve at draw time.
final class EffectSliderCell: NSSliderCell {
    /// The accent color for the fill and a line on the knob, else a gray fill and no line. The line shows
    /// a value whose fill is under the knob.
    var accent = false
    var neutral: Int?
    /// The track of the last draw.
    private(set) var bar = NSRect.zero

    private var knob: NSRect { knobRect(flipped: controlView?.isFlipped ?? true) }

    /// The center of the knob at `value`.
    private func x(_ value: Int) -> CGFloat {
        let width = controlView?.bounds.width ?? 0
        let fraction = (Double(value) - minValue) / (maxValue - minValue)
        return knob.width / 2 + CGFloat(fraction) * (width - knob.width)
    }

    var fillShape: NSRect {
        let (start, end) = (neutral.map { x($0) } ?? bar.minX, knob.midX)
        return NSRect(x: min(start, end), y: bar.minY, width: abs(end - start), height: bar.height)
    }

    var tickShape: NSRect? {
        neutral.map { NSRect(x: x($0) - 0.75, y: bar.midY - 5, width: 1.5, height: 10) }
    }

    /// The center is on the center line of the track. The system knob is lower.
    var knobShape: NSRect { NSRect(x: knob.midX - 4, y: bar.midY - 8, width: 8, height: 16) }

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        bar = rect
        Self.fill(rect, .quaternaryLabelColor)
        // The tick comes before the fill, so it covers no part of a short fill.
        if let tickShape { Self.fill(tickShape, .popoverQuietText) }
        // Not the secondary color: in Dark Mode it is brighter on the popover than the accent.
        Self.fill(fillShape, accent ? .controlAccentColor : .tertiaryLabelColor)
    }

    override func drawKnob(_ knobRect: NSRect) {
        let shape = Self.capsule(knobShape)
        NSColor.white.setFill()
        shape.fill()
        NSColor(white: 0, alpha: 0.3).setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
        if accent { Self.fill(knobShape.insetBy(dx: 3, dy: 4), .controlAccentColor) }
    }

    private static func capsule(_ rect: NSRect) -> NSBezierPath {
        let radius = min(rect.width, rect.height) / 2
        return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }

    static func fill(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        capsule(rect).fill()
    }
}
