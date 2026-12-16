import AppKit
import DirigibleCore
import SwiftUI

extension TrackHeaders {
    /// The header widths from which row 1 shows the pan dial: the `FX` off gates plus the 26 pt of
    /// the dial and its spacing, so the name of a plain row keeps its 54 or 60 pt next to both
    /// (`HeaderRowTests.thePanDialShowsFromItsGate`). Under them the dial hides first and the other
    /// gates of the row stay as measured. Center Pan of the header menu still acts.
    static let panWidth = fxOffWidth + PanDial.size + 8
    static let panTwoLineWidth = fxOffTwoLineWidth + PanDial.size + 8

    static func showsPan(width: Double, twoLines: Bool) -> Bool {
        width >= (twoLines ? panTwoLineWidth : panWidth)
    }
}

/// The pan dial of a header row (decision 0085, pan panel verdict): a knob from L 100 to R 100. A
/// drag plays its value at once with no edit, and the mouse-up makes one edit, as `TrackFader` does.
struct TrackPanDial: NSViewRepresentable {
    let model: SessionWindow
    let track: Track

    func makeNSView(context: Context) -> PanDial { PanDial() }

    func updateNSView(_ view: PanDial, context: Context) {
        view.update(
            model: model, track: track.id, name: track.name, stereo: track.layout == .stereo, pan: track.pan,
            enabled: context.environment.isEnabled)
    }
}

/// The knob of `TrackPanDial`. Its value is the pan position. The drag is relative: up or right
/// moves toward R by 1 step for each point, and with Shift by 1 step for each 4 points.
final class PanDial: NSSlider {
    static let size = 18.0

    override class var cellClass: AnyClass? {
        get { PanDialCell.self }
        set {}
    }

    weak var model: SessionWindow?
    var track: TrackID = ""
    var name = ""
    var stereo = false
    /// The session pan of the track.
    private(set) var stored = TrackPan.center
    /// The start position, the drag travel in steps, and the last drag value, between `beginDrag`
    /// and `endDrag`.
    private var drag: (start: Int, steps: Double, pan: TrackPan)?
    var dragging: Bool { drag != nil }
    /// The session revision and the time of the last mouse-up that made an edit.
    private var clickEdit: (revision: Int, time: TimeInterval)?
    /// The value tag above the knob during a drag, in the content view of the window.
    private var dragLabel: NSTextField?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        minValue = Double(TrackPan.range.lowerBound)
        maxValue = Double(TrackPan.range.upperBound)
        isContinuous = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("PanDial has no coder") }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.size, height: Self.size) }

    /// No inset, so the knob draws in its 18 pt frame and not over the row neighbours.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    /// The session value of the row. During a drag the knob keeps the drag value.
    func update(model: SessionWindow, track: TrackID, name: String, stereo: Bool, pan: TrackPan, enabled: Bool) {
        self.model = model
        self.track = track
        self.name = name
        self.stereo = stereo
        stored = pan
        isEnabled = enabled
        if !dragging { show(pan) }
    }

    /// The knob at `pan` and its tooltip.
    func show(_ pan: TrackPan) {
        if doubleValue != Double(pan.position) { doubleValue = Double(pan.position) }
        let help = Self.help(pan, stereo: stereo) { $0.text }
        if toolTip != help { toolTip = help }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Mouse

    /// The drag tracks the mouse here until the mouse-up. A double-click or an Option-click sets C.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.clickCount >= 2 || event.modifierFlags.contains(.option) {
            // The first click of a double-click can move the knob a step and make an edit. The reset
            // joins that edit, so a double-click is one undo step.
            if event.clickCount >= 2, let click = clickEdit,
                event.timestamp - click.time < NSEvent.doubleClickInterval
            {
                model?.resetPan(track, joining: click.revision)
            } else {
                model?.resetPan(track)
            }
            clickEdit = nil
            return
        }
        beginDrag()
        defer { endDrag() }
        var last = event.locationInWindow
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type == .leftMouseDragged
        {
            let point = next.locationInWindow
            dragBy(point.x - last.x + point.y - last.y, fine: next.modifierFlags.contains(.shift))
            last = point
        }
    }

    func beginDrag() {
        drag = (stored.position, 0, stored)
    }

    /// One drag step of `points` toward R. The travel stops at each end, so a turn back acts at once.
    func dragBy(_ points: Double, fine: Bool) {
        guard var drag else { return }
        let range = TrackPan.range
        drag.steps = min(
            Double(range.upperBound - drag.start),
            max(Double(range.lowerBound - drag.start), drag.steps + points / (fine ? 4 : 1)))
        guard let pan = try? TrackPan(drag.start + Int(drag.steps.rounded())), pan != drag.pan else {
            self.drag = drag
            return
        }
        drag.pan = pan
        self.drag = drag
        show(pan)
        showDragLabel(pan)
        model?.previewPan(pan, track: track)
    }

    /// A drag that ends at the start value makes no edit. A commit that the studio refuses shows
    /// the session pan again.
    func endDrag() {
        guard let drag else { return }
        self.drag = nil
        dragLabel?.removeFromSuperview()
        dragLabel = nil
        let edited = model?.commitPan(drag.pan, track: track) ?? false
        clickEdit = edited ? model?.studio.map { ($0.sessionRevision, ProcessInfo.processInfo.systemUptime) } : nil
        show(edited ? drag.pan : stored)
    }

    /// The label is a tag above the knob, over the row, so the row keeps its layout and the tag
    /// covers no text of the row.
    private func showDragLabel(_ pan: TrackPan) {
        guard let content = window?.contentView else { return }
        let label = dragLabel ?? NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.drawsBackground = true
        label.backgroundColor = .controlBackgroundColor
        label.wantsLayer = true
        label.layer?.cornerRadius = 3
        label.layer?.masksToBounds = true
        label.stringValue = Self.short(pan) { $0.text }
        label.sizeToFit()
        label.frame.size.width += 6
        let knob = convert(bounds, to: content)
        let y = content.isFlipped ? knob.minY - label.frame.height - 1 : knob.maxY + 1
        label.frame.origin = NSPoint(x: knob.midX - label.frame.width / 2, y: y)
        if label.superview == nil { content.addSubview(label) }
        dragLabel = label
    }

    /// The wheel scrolls the view and never changes the pan.
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    // MARK: Keyboard

    /// Keyboard navigation (Full Keyboard Access) gives the key focus; a click keeps it on the timeline.
    override var acceptsFirstResponder: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }

    /// An arrow key makes one edit of 1 step, and with Shift of 10 steps. Space goes to the menu.
    override func keyDown(with event: NSEvent) {
        let step: Int? =
            switch event.specialKey {
            case .upArrow?, .rightArrow?: 1
            case .downArrow?, .leftArrow?: -1
            default: nil
            }
        if let step {
            if isEnabled { model?.stepPan(by: event.modifierFlags.contains(.shift) ? step * 10 : step, track: track) }
        } else if event.keyCode != 49 || NSApp.mainMenu?.performKeyEquivalent(with: event) != true {
            super.keyDown(with: event)
        }
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
    }

    // MARK: Accessibility

    override func accessibilityLabel() -> String? { Self.label(name, stereo: stereo) { $0.text } }

    override func accessibilityValueDescription() -> String? {
        Self.spoken(drag?.pan ?? stored) { $0.text }
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard isEnabled else { return false }
        model?.stepPan(by: 1, track: track)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard isEnabled else { return false }
        model?.stepPan(by: -1, track: track)
        return true
    }

    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard isEnabled, let position = (accessibilityValue as? NSNumber)?.doubleValue,
            let pan = try? TrackPan(Int(position.rounded()))
        else { return }
        model?.setPan(pan, tracks: [track])
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [
            NSAccessibilityCustomAction(name: L10n.trackPanReset.text) { [weak self] in
                guard let self, isEnabled else { return false }
                model?.resetPan(track)
                return true
            }
        ]
    }

    // MARK: Text

    /// "L 30", "C", or "R 30". `text` gives the value of a key, so a test can read a table.
    static func short(_ pan: TrackPan, text: (L10n) -> String) -> String {
        side(pan, text: text, left: .trackPanShortLeft, center: .trackPanShortCenter, right: .trackPanShortRight)
    }

    /// "Left 30", "Center", or "Right 30": the VoiceOver value.
    static func spoken(_ pan: TrackPan, text: (L10n) -> String) -> String {
        side(pan, text: text, left: .trackPanValueLeft, center: .trackPanValueCenter, right: .trackPanValueRight)
    }

    /// The tooltip: "Pan: L 30" and the reset gestures for a mono track, "Balance: L 30" and the
    /// reset gestures for a stereo track.
    static func help(_ pan: TrackPan, stereo: Bool, text: (L10n) -> String) -> String {
        String(format: text(stereo ? .trackBalanceHelp : .trackPanHelp), short(pan, text: text))
    }

    /// "Pan, Host" for a mono track, "Balance, Host" for a stereo track.
    static func label(_ name: String, stereo: Bool, text: (L10n) -> String) -> String {
        String(format: text(stereo ? .trackBalanceLabel : .trackPanLabel), name)
    }

    private static func side(_ pan: TrackPan, text: (L10n) -> String, left: L10n, center: L10n, right: L10n) -> String {
        switch pan.position {
        case 0: text(center)
        case ..<0: String(format: text(left), -pan.position)
        default: String(format: text(right), pan.position)
        }
    }
}

/// The drawing of `PanDial`: at C a faint ring and a tick at 12 o'clock; panned, an accent arc from
/// 12 o'clock to the position and an accent tick. The arc shape is the cue with no color. The colors
/// resolve at draw time, so a change of appearance draws the right ones.
final class PanDialCell: NSSliderCell {
    /// The sweep from L 100 to R 100, in degrees, with C at 12 o'clock.
    static let sweep = 270.0

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let flipped = controlView.isFlipped
        let center = NSPoint(x: cellFrame.midX, y: cellFrame.midY)
        let radius = min(cellFrame.width, cellFrame.height) / 2 - 1.75
        // Degrees counterclockwise from 3 o'clock, with y up.
        func angle(_ position: Double) -> Double { 90 - position / 100 * Self.sweep / 2 }
        func point(_ degrees: Double, _ distance: Double) -> NSPoint {
            let radians = degrees * .pi / 180
            let y = distance * sin(radians)
            return NSPoint(x: center.x + distance * cos(radians), y: center.y + (flipped ? -y : y))
        }
        func arc(from start: Double, to end: Double) -> NSBezierPath {
            // A flipped view turns the angles the other way.
            let (from, to) = flipped ? (-start, -end) : (start, end)
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: from, endAngle: to, clockwise: to < from)
            path.lineCapStyle = .round
            return path
        }
        let position = doubleValue
        let accent: NSColor = isEnabled ? .controlAccentColor : .tertiaryLabelColor
        let ring = arc(from: angle(-100), to: angle(100))
        ring.lineWidth = 1.5
        NSColor.tertiaryLabelColor.setStroke()
        ring.stroke()
        if position != 0 {
            let value = arc(from: angle(0), to: angle(position))
            value.lineWidth = 2
            accent.setStroke()
            value.stroke()
        }
        let tick = NSBezierPath()
        tick.move(to: point(angle(position), radius * 0.25))
        tick.line(to: point(angle(position), radius * 0.8))
        tick.lineWidth = 1.5
        tick.lineCapStyle = .round
        (position == 0 ? (isEnabled ? NSColor.secondaryLabelColor : .tertiaryLabelColor) : accent).setStroke()
        tick.stroke()
    }
}
