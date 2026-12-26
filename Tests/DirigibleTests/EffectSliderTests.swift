import AppKit
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The shared slider of the effect values (criteria C3, C5, and C7 of run ui-polish-release-9), with no
/// SwiftUI host. The drag tracks the mouse in a loop that reads the event queue, so the tests call
/// `beginDrag`, `follow`, and `endDrag`, as `mouseDown` does. The on-screen check covers the real drag.
@Suite(.serialized) @MainActor struct EffectSliderTests {
    /// The model and the views of the popover tests, for the tests that host the EQ section.
    let popover: TrackFXPopoverTests

    init() throws { popover = try TrackFXPopoverTests() }

    /// What a slider asked its section to do. Each commit makes an edit with a new revision.
    @MainActor final class Calls {
        var previews: [Int] = []
        var commits: [Int] = []
        var resets: [Int?] = []
        var drag: Int?
    }

    /// A slider of 135 pt, the width in the popover in Italian, the language with the widest labels.
    static func slider(
        _ scale: EffectScale, value: Int, used: Bool = true, plays: Bool = true, moveTurnsOn: Bool = true
    ) -> (EffectSliderView, Calls) {
        let calls = Calls()
        let view = EffectSliderView()
        view.frame = NSRect(x: 0, y: 0, width: 135, height: 18)
        let edits = EffectSliderEdits(
            preview: { calls.previews.append($0) },
            commit: { value in
                calls.commits.append(value)
                return calls.commits.count
            },
            reset: { calls.resets.append($0) })
        view.update(
            EffectSlider(
                scale: scale, value: value, used: used, plays: plays, moveTurnsOn: moveTurnsOn, label: "Mid gain",
                text: { "\($0) steps" }, edits: edits, drag: Binding(get: { calls.drag }, set: { calls.drag = $0 })),
            enabled: true)
        return (view, calls)
    }

    @discardableResult static func draw(_ view: NSView) throws -> NSBitmapImageRep {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    static func cell(_ view: EffectSliderView) throws -> EffectSliderCell {
        try #require(view.cell as? EffectSliderCell)
    }

    /// C5: an EQ gain fills from 0 dB to the knob, on the left for a cut and on the right for a boost,
    /// with a tick at 0 dB that is higher than the track. Near input: a value with no neutral point
    /// fills from the low end and has no tick.
    @Test func theFillStartsAtTheNeutralPoint() throws {
        for (tenths, left, right) in [(-120, 0.0, 0.5), (0, 0.5, 0.5), (120, 0.5, 1.0)] {
            let (view, _) = Self.slider(.eqGain, value: tenths)
            try Self.draw(view)
            let cell = try Self.cell(view)
            // The travel of the knob center starts half a system knob from each end.
            let half: Double = cell.knobRect(flipped: view.isFlipped).width / 2
            let travel: Double = 135 - 2 * half
            let (start, end) = (half + left * travel, half + right * travel)
            let minX: Double = cell.fillShape.minX
            let maxX: Double = cell.fillShape.maxX
            #expect(abs(minX - start) < 1 && abs(maxX - end) < 1, "\(tenths)")
            let tick = try #require(cell.tickShape, "a gain has a tick")
            let middle: Double = tick.midX
            #expect(abs(middle - 67.5) < 1 && tick.height > cell.fillShape.height, "the tick of \(tenths): \(tick)")
            #expect(cell.fillShape.height > 0, "the track is drawn")
        }

        let (view, _) = Self.slider(.compression, value: 50)
        try Self.draw(view)
        let cell = try Self.cell(view)
        let minX: Double = cell.fillShape.minX
        let maxX: Double = cell.fillShape.maxX
        // The system track starts 2 pt from the edge of the slider.
        #expect(minX < 3 && abs(maxX - 67) < 2 && cell.tickShape == nil, "Compression fills from its low end")
    }

    /// The pixels of the accent color in the drawn slider.
    private func accentPixels(_ view: EffectSliderView, _ mode: NSAppearance.Name) throws -> Int {
        view.appearance = NSAppearance(named: mode)
        let bitmap = try Self.draw(view)
        var resolved: NSColor?
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.controlAccentColor.usingColorSpace(.sRGB)
        }
        let accent = try #require(resolved)
        var count = 0
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9
                else { continue }
                let red: Double = abs(color.redComponent - accent.redComponent)
                let green: Double = abs(color.greenComponent - accent.greenComponent)
                let blue: Double = abs(color.blueComponent - accent.blueComponent)
                if max(red, green, blue) < 0.1 { count += 1 }
            }
        }
        return count
    }

    /// C5: an effect that plays shows it at each gain, also at 0 and at 0.5 dB, where the knob covers
    /// the fill. A bypassed effect shows none, and in a drag it shows what the release gives.
    @Test func onlyAnEffectThatPlaysHasTheAccent() throws {
        for mode in [NSAppearance.Name.aqua, .darkAqua] {
            for tenths in [-20, 0, 5, 10, 20] {
                let (on, _) = Self.slider(.eqGain, value: tenths)
                #expect(try accentPixels(on, mode) > 0, "on at \(tenths), \(mode.rawValue)")
                let (off, _) = Self.slider(.eqGain, value: tenths, plays: false)
                #expect(try accentPixels(off, mode) == 0, "bypassed at \(tenths), \(mode.rawValue)")

                off.beginDrag()
                #expect(try accentPixels(off, mode) == 0, "a drag at its start, \(tenths), \(mode.rawValue)")
                off.follow(Double(tenths + 30))
                #expect(try accentPixels(off, mode) > 0, "a drag that moved from \(tenths), \(mode.rawValue)")
                off.follow(Double(tenths))
                #expect(try accentPixels(off, mode) == 0, "a drag back at \(tenths), \(mode.rawValue)")
            }
            let (match, _) = Self.slider(.matchAmount, value: 40, plays: false, moveTurnsOn: false)
            match.beginDrag()
            match.follow(60)
            #expect(try accentPixels(match, mode) == 0, "a move that keeps the bypass, \(mode.rawValue)")
        }
    }

    /// C5: the drawn knob is 8 by 16 pt, and a press anywhere on the wider system knob drags it. The
    /// value at the center of the knob is the value of the slider.
    @Test func theKnobIsNarrowAndItsPressAreaIsNot() throws {
        for tenths in [-120, -20, 0, 55, 120] {
            let (view, _) = Self.slider(.eqGain, value: tenths)
            try Self.draw(view)
            let cell = try Self.cell(view)
            let (drawn, press) = (cell.knobShape, cell.knobRect(flipped: view.isFlipped))
            #expect(drawn.size == NSSize(width: 8, height: 16) && press.width >= 14, "\(drawn), \(press)")
            #expect(abs(drawn.midX - press.midX) < 0.01)
            #expect(view.onThumb(NSPoint(x: press.minX + 1, y: press.midY)), "the left edge, \(tenths)")
            #expect(view.onThumb(NSPoint(x: press.maxX - 1, y: press.midY)), "the right edge, \(tenths)")
            #expect(!view.onThumb(NSPoint(x: tenths > 0 ? 1 : 134, y: press.midY)), "the far end")
            #expect(abs(view.amount(atX: press.midX) - Double(tenths)) < 2, "the value under the knob")
        }
        let (view, _) = Self.slider(.eqGain, value: 0)
        #expect(view.amount(atX: -30) == -120 && view.amount(atX: 500) == 120, "a drag outside stops at an end")
    }

    /// The drawn knob has its center on the center line of its track, and the knobs of two rows have
    /// 4 pt or more between them.
    @Test func theKnobSitsOnItsTrack() async throws {
        let (model, _) = try await popover.model()
        let (window, sliders) = try await gains(model)
        var knobs: [NSRect] = []
        for band in EQBand.allCases {
            let view = try #require(sliders[band])
            try Self.draw(view)
            let cell = try Self.cell(view)
            let knob: Double = cell.knobShape.midY
            let bar: Double = cell.fillShape.midY
            #expect(abs(knob - bar) < 0.01, "the knob at \(knob), the track at \(bar)")
            knobs.append(view.convert(cell.knobShape, to: window.contentView))
        }
        for (first, second) in zip(knobs, knobs.dropFirst()) {
            let gap = max(second.minY - first.maxY, first.minY - second.maxY)
            #expect(gap >= 4, "\(gap) pt between two knobs")
        }
        await model.close()
    }

    /// C3: an arrow and a Shift-arrow each make one edit with the step of the value, also twice with
    /// no session update between them (a held key). A slider that is off takes no key.
    @Test func anArrowAndAShiftArrowStepEachValue() throws {
        let rows: [(scale: EffectScale, value: Int, commits: [Int])] = [
            (.eqGain, 20, [25, 30, 0, -5]), (.deessAmount, 10, [11, 12, 7, 6]),
            (.frequency(top: 16_000), 6_000, [6_100, 6_200, 5_200, 5_100]), (.threshold, -55, [-54, -53, -58, -59]),
            (.gateRange, 10, [11, 12, 7, 6]), (.compression, 50, [51, 52, 42, 41]),
            (.matchAmount, 75, [76, 77, 67, 66]),
        ]
        for (scale, value, commits) in rows {
            let (view, calls) = Self.slider(scale, value: value)
            view.keyDown(with: arrowKey(.right))
            view.keyDown(with: arrowKey(.up))
            view.keyDown(with: arrowKey(.left, shift: true))
            view.keyDown(with: arrowKey(.down))
            #expect(calls.commits == commits && calls.previews == [], "\(scale)")
        }

        let (view, calls) = Self.slider(.eqGain, value: 20)
        view.isEnabled = false
        #expect(!view.step(with: arrowKey(.right)) && calls.commits == [], "a slider that is off")
    }

    /// C5: a slider that takes no input, as during a take, is dim. An effect that is off is not dim: a
    /// move turns it on.
    @Test func onlyASliderThatTakesNoInputIsDim() async throws {
        let (model, studio) = try await popover.model()
        let (window, views) = try await sliders(LiveSection(model: model, value: .eqGain))
        func untilOpacity(_ opacity: Double, _ message: String) async {
            await until("the opacity is \(opacity): \(message)") {
                window.contentView?.layoutSubtreeIfNeeded()
                return views.map(TrackFXPopoverTests.opacity) == [opacity, opacity, opacity]
            }
        }
        await untilOpacity(1, "an effect that is off")
        studio.transport = .recording(take: 1)
        await untilOpacity(0.5, "a take")
        studio.transport = .idle
        await untilOpacity(1, "after the take")
        window.close()
        await model.close()
    }

    /// In a take, a press on a slider and its drag stop there, with no edit: the popover, which is behind
    /// the content, detaches at a drag.
    @Test func aSliderThatIsOffKeepsADrag() async throws {
        final class Behind: NSView {
            var events: [NSEvent.EventType] = []
            override func mouseDown(with event: NSEvent) { events.append(event.type) }
            override func mouseDragged(with event: NSEvent) { events.append(event.type) }
        }
        let (model, studio) = try await popover.model()
        let (window, views) = try await sliders(LiveSection(model: model, value: .eqGain))
        let (host, mid) = (try #require(window.contentView), views[1])
        let behind = Behind(frame: host.frame)
        window.contentView = behind
        host.frame = behind.bounds
        behind.addSubview(host)
        await popover.settle(window)
        let point = mid.convert(NSPoint(x: mid.bounds.midX, y: mid.bounds.midY), to: nil)
        #expect(behind.hitTest(point) === mid, "a slider that is on takes the press itself")

        let revision = studio.sessionRevision
        studio.transport = .recording(take: 1)
        await until("the slider is off") {
            window.contentView?.layoutSubtreeIfNeeded()
            return !mid.isEnabled
        }
        let hit = try #require(behind.hitTest(point))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseDragged(with: event) }
        }
        #expect(behind.events == [] && studio.sessionRevision == revision, "the press on \(hit)")
        studio.transport = .idle
        window.close()
        await model.close()
    }

    /// The reset of an effect that is not used does nothing, but a reset that joins the edit of a first
    /// click takes that edit back.
    @Test func aResetOfAnUnusedEffectOnlyJoinsAClick() {
        for used in [true, false] {
            var resets: [Int?] = []
            let slider = EffectSlider(
                scale: .eqGain, value: 0, used: used, plays: used, label: "Mid gain", text: { "\($0)" },
                edits: EffectSliderEdits(preview: { _ in }, commit: { _ in nil }, reset: { resets.append($0) }),
                drag: .constant(nil))
            slider.reset(joining: nil)
            slider.reset(joining: 7)
            #expect(resets == (used ? [nil, 7] : [7]), "used \(used)")
        }
    }

    /// C7: VoiceOver reads the label and the value with its unit, and a step has the size of the table.
    /// The value follows a drag.
    @Test func eachSliderHasItsLabelValueAndStep() {
        let (view, calls) = Self.slider(.compression, value: 50)
        #expect(view.accessibilityLabel() == "Mid gain" && view.accessibilityValueDescription() == "50 steps")
        #expect(view.accessibilityPerformIncrement() && view.accessibilityPerformDecrement())
        #expect(calls.commits == [55, 50])
        view.beginDrag()
        view.follow(80)
        #expect(view.accessibilityValueDescription() == "80 steps" && calls.drag == 80)
        view.endDrag()
        #expect(calls.drag == nil && calls.commits == [55, 50, 80])
    }
}

enum ArrowKey {
    case left, right, up, down

    var character: Int {
        switch self {
        case .left: NSLeftArrowFunctionKey
        case .right: NSRightArrowFunctionKey
        case .up: NSUpArrowFunctionKey
        case .down: NSDownArrowFunctionKey
        }
    }

    var code: UInt16 {
        switch self {
        case .left: 123
        case .right: 124
        case .up: 126
        case .down: 125
        }
    }
}

/// A key-down of an arrow key, as the keyboard sends it.
@MainActor func arrowKey(_ arrow: ArrowKey, shift: Bool = false, in window: NSWindow? = nil) -> NSEvent {
    let characters = String(Character(UnicodeScalar(UInt32(arrow.character))!))
    return NSEvent.keyEvent(
        with: .keyDown, location: .zero,
        modifierFlags: shift ? [.shift, .function, .numericPad] : [.function, .numericPad],
        timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: arrow.code)!
}
