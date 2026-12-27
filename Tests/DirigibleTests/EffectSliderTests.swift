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
