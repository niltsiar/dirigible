import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The selection paths of the pane, the tint, and the clears of the pane selection (criteria P7,
/// P9).
extension TranscriptSelectionTests {
    /// An arrow key with `flags`: 123 Left, 124 Right, 125 Down, 126 Up.
    func arrow(_ code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) -> NSEvent {
        let character = [123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey][
            Int(code), default: NSUpArrowFunctionKey]
        let text = String(Character(UnicodeScalar(UInt16(character))!))
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags.union([.numericPad, .function]), timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code)!
    }
}
