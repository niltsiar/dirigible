import AppKit
import DirigibleAudio
import DirigibleCore
import Testing

@testable import DirigibleApp

/// A plain key event: Space (49), J (38), K (40), or L (37).
@MainActor func key(
    _ type: NSEvent.EventType, _ characters: String, code: UInt16, at time: TimeInterval = 0, repeat: Bool = false,
    in window: NSWindow? = nil
) -> NSEvent {
    NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: [], timestamp: time, windowNumber: window?.windowNumber ?? 0,
        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: `repeat`,
        keyCode: code)!
}

/// A plain transport key yields to text (timeline-playback criterion 19, plan gate 1 item 4).
/// The windows are real, and the key goes to their field editor (probe K3).
@MainActor struct TypingKeyTests {
    let app = AppDelegate(recordings: nil)

    /// A window with one text field. `focus` makes the field the first responder.
    func window(_ window: NSWindow, focus: Bool) throws -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(focus ? field : nil))
        return field
    }

    /// Run 2026-10-05-alert-return-hang C1: a window with no Return button (the export progress
    /// sheet) is a panel where no responder uses the key. AppKit routes the key
    /// from `NSWindow.keyDown` to the main menu, as the hang sample shows. The main menu has the
    /// forwarding items of Rename Track (Return) and Play (Space), as SwiftUI builds them. The
    /// item stops a loop at depth 3, so the test fails and does not hang.
    @Test(arguments: [("\r", UInt16(36)), (" ", UInt16(49))])
    func anUnusedKeyDoesNotReenterItsMenuItem(character: String, code: UInt16) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        let event = key(.keyDown, character, code: code, in: panel)
        let item = ForwardingItem { [app] in
            if character == " " {
                app.transport(.playStop, event: event, in: panel)
            } else {
                app.timeline(.renameTrack, event: event, in: panel)
            }
        }
        let menu = NSMenu()
        let top = NSMenuItem(title: "Test", action: nil, keyEquivalent: "")
        top.submenu = NSMenu(title: "Test")
        let entry = NSMenuItem(title: "Forward", action: #selector(ForwardingItem.fire(_:)), keyEquivalent: character)
        entry.keyEquivalentModifierMask = []
        entry.target = item
        top.submenu?.addItem(entry)
        menu.addItem(top)
        let saved = NSApp.mainMenu
        NSApp.mainMenu = menu
        defer { NSApp.mainMenu = saved }

        item.fire(nil)

        // AppKit routes the unused key back once; that call ends it.
        #expect(item.calls == 2, "the key re-entered its menu item: \(item.calls) calls")
    }
}

/// A menu item action that runs `body`, and stops a nested call at depth 3.
@MainActor final class ForwardingItem: NSObject {
    let body: () -> Void
    private(set) var calls = 0
    private var depth = 0

    init(_ body: @escaping () -> Void) { self.body = body }

    @objc func fire(_ sender: Any?) {
        calls += 1
        guard depth < 3 else { return }
        depth += 1
        defer { depth -= 1 }
        body()
    }
}

/// J and L: a tap latches, a hold of 0.3 s or more plays while held (criterion 23, probe H1).
@MainActor struct TransportKeyTests {
    /// The Studio of the key window: any object will do.
    let studio = NSObject()

    @Test func aHoldReleasesAndATapLatches() {
        var hold = ShuttleHold<NSObject>()
        let l = { (type: NSEvent.EventType, time: TimeInterval, again: Bool) in
            key(type, "l", code: 37, at: time, repeat: again)
        }

        #expect(hold.handle(l(.keyDown, 10, false), target: studio) == .pass)
        #expect(hold.handle(l(.keyDown, 10.2, true), target: studio) == .drop, "an auto-repeat")
        #expect(hold.handle(l(.keyUp, 10.3, false), target: studio) == .release(studio), "a hold of 0.3 s")

        #expect(hold.handle(l(.keyDown, 20, false), target: studio) == .pass)
        #expect(hold.handle(l(.keyUp, 20.1, false), target: studio) == .pass, "a tap latches")

        // Text focus: every key-down passes, and its key-up does nothing.
        #expect(hold.handle(l(.keyDown, 30, false), target: nil) == .pass)
        #expect(hold.handle(l(.keyDown, 30.2, true), target: nil) == .pass)
        #expect(hold.handle(l(.keyUp, 30.5, false), target: nil) == .pass)

        // The key-up reads only the stored key-down (plan gate 2 item 6).
        #expect(hold.handle(l(.keyDown, 40, false), target: studio) == .pass)
        #expect(hold.handle(l(.keyUp, 40.5, false), target: nil) == .release(studio))

        // K is not a hold key.
        #expect(hold.handle(key(.keyDown, "k", code: 40, at: 50), target: studio) == .pass)
        #expect(hold.handle(key(.keyUp, "k", code: 40, at: 51), target: studio) == .pass)

        #expect(hold.handle(key(.keyDown, "l", code: 35, at: 60), target: studio) == .pass)
        #expect(hold.handle(key(.keyUp, "l", code: 35, at: 61), target: studio) == .release(studio), "l on Dvorak")
        #expect(hold.handle(key(.keyDown, " ", code: 49, at: 70, repeat: true), target: studio) == .drop, "held Space")
    }
}

/// The record time left (criterion 20). The time text is in `ChromeTests`.
struct TransportTextTests {
    /// 7 bytes for each sample and channel after 1 GB and the WAV bytes of the take. Control:
    /// free space below the margin gives 0.
    @Test func remainingRecordTimeLeavesTheMargin() {
        #expect(
            remainingRecordTime(free: 1_000_000_000 + 2_016_000 + 500, wav: 500, channels: 2, rate: 48_000)
                == .seconds(3))
        #expect(remainingRecordTime(free: 900_000_000, wav: 0, channels: 1, rate: 48_000) == .zero)
        #expect(remainingRecordTime(free: 2_000_000_000, wav: 0, channels: 0, rate: 48_000) == .zero)
    }
}
