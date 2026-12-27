import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The key view loop of the index pane.
extension SessionIndexWindowTests {
    /// The pull-down of the pane footer: in the pane, below the list.
    func indexFooter(below table: NSView, in window: NSWindow) -> NSPopUpButton? {
        views(NSPopUpButton.self, in: window.contentView).first {
            $0.pullsDown && frame($0).maxX < frame(table).maxX + 1 && frame($0).maxY <= frame(table).minY + 1
        }
    }
}
