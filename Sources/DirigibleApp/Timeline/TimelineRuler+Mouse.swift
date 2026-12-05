import AppKit
import DirigibleCore
import DirigibleTimeline

extension TimelineRuler {
    var timeline: TimelineScrollView? { scrollView as? TimelineScrollView }

    /// The document x and the ruler y of an event.
    func place(_ event: NSEvent) -> Place? {
        guard let timeline else { return nil }
        let x = Double(timeline.lanes.convert(event.locationInWindow, from: nil).x)
        return .ruler(x: x, y: Double(convert(event.locationInWindow, from: nil).y))
    }

    /// True for a place over the lanes in view. The part of the ruler over the track headers shows
    /// no time, so a press or a menu there does nothing; a drag that started over the lanes goes on.
    func overLanes(_ place: Place) -> Bool {
        guard case .ruler(let x, _) = place, let shown = timeline?.shown else { return false }
        return x >= Double(shown.minX)
    }

    /// The lanes become the first responder, so Esc reaches the gesture also when a track name
    /// field had the focus (plan gate 2 item 1). The typed text saves first, as at a lane
    /// mouse-down, so a marker draft keeps its marker. A double-click on a flag shows the Marker
    /// pane; the press still goes to the gesture, so a drag after it moves the flag (C9). The
    /// Command state of the event goes to the lanes before the press, as a lane mouse-down does.
    override func mouseDown(with event: NSEvent) {
        guard let timeline, let place = place(event), overLanes(place) else { return }
        window?.makeFirstResponder(timeline.lanes)
        model?.commitDrafts()
        // Before the press: the target is nil during a gesture.
        var flag: MarkerID?
        if event.clickCount == 2, case .ruler(let x, _) = place { flag = timeline.menuTarget(at: x)?.marker }
        let flags = event.modifierFlags
        timeline.lanes.commandHeld = flags.contains(.command)
        timeline.mouse(.down(place, shift: flags.contains(.shift), command: flags.contains(.command)))
        showCursor(event)
        if let flag, let model {
            model.timeline.marker = flag
            model.showMarkerInfo()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let place = place(event) else { return }
        timeline?.lanes.commandHeld = event.modifierFlags.contains(.command)
        timeline?.mouse(.drag(place))
        timeline?.dragPointer = (event.locationInWindow, ruler: true)
        showCursor(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let place = place(event) else { return }
        timeline?.mouse(.up(place))
        showCursor(event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hoverCursor(event) }
    override func cursorUpdate(with event: NSEvent) { hoverCursor(event) }

    /// The arrow over the track headers, else the cursor of the gesture.
    private func hoverCursor(_ event: NSEvent) {
        guard let place = place(event), overLanes(place) else { return NSCursor.arrow.set() }
        showCursor(event)
    }

    private func showCursor(_ event: NSEvent) {
        guard let place = place(event), let kind = timeline?.cursor(at: place) else { return }
        NSCursor.timeline(kind).set()
    }
}
