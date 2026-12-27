import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The place and the form of the empty state beside the inspector (run ui-polish-chrome
/// criteria C1 to C6). The test process shows the string keys.
extension EmptyStateTests {
    /// The alignment rect of `view` in window coordinates.
    func frame(_ view: NSView) -> NSRect { view.convert(view.alignmentRect(forFrame: view.bounds), to: nil) }

    /// The Add Track button and the Add Call Tracks menu, once they show.
    func actions(_ window: NSWindow) async throws -> (add: NSButton, call: NSPopUpButton) {
        var found: (NSButton, NSPopUpButton)?
        await until("the empty state shows its actions") {
            window.contentView?.layoutSubtreeIfNeeded()
            let buttons = views(NSButton.self, under: window.contentView).filter { !($0 is NSPopUpButton) }
            let menus = views(NSPopUpButton.self, under: window.contentView)
            guard buttons.count == 1, menus.count == 1 else { return false }
            found = (buttons[0], menus[0])
            return true
        }
        let (add, call) = try #require(found)
        return (add, call)
    }
}
