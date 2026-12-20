import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp

/// Each control of the effects popover is reachable on each screen (criterion C13 of run track-gate):
/// the sections scroll in a height capped at the room on the screen of the `FX` button.
extension TrackFXPopoverTests {
    /// The height of the popover of track t1 at `cap`, and whether its sections scroll.
    func shown(_ model: SessionWindow, cap: CGFloat) async throws -> (height: Double, scrolls: Bool) {
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1", maxHeight: cap))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 2_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.contentView = host
        await settle(window)
        host.setFrameSize(host.fittingSize)
        await settle(window)
        let scroll = try #require(Self.views(host).compactMap { $0 as? NSScrollView }.first, "the sections scroll view")
        let document = scroll.documentView?.frame.height ?? 0
        return (host.fittingSize.height, document > scroll.contentView.bounds.height + 1)
    }

    /// A content over the cap gets the cap and scrolls. Near input: a cap 100 pt over the content
    /// keeps the content height, with no scroll.
    @Test func aPopoverOverTheCapScrollsAtTheCap() async throws {
        let (model, _) = try await model()
        let full = try await shown(model, cap: .infinity)
        let capped = try await shown(model, cap: 300)
        let under = try await shown(model, cap: full.height + 100)

        #expect(full.height > 400, "the closed popover is \(full.height) pt")
        #expect(capped.height == 300 && capped.scrolls, "over the cap: \(capped)")
        #expect(under.height == full.height && !under.scrolls, "under the cap: \(under), content \(full.height) pt")
        await model.close()
    }

    /// The cap is the room on the side of the `FX` button with more room in the visible frame, less
    /// 24 pt for the arrow and the frame of the popover: NSPopover moves a content that does not fit
    /// under the button to another side of it. Near input: a button near the top gets the room under it.
    @Test func theCapIsTheRoomOnTheSideWithMoreRoom() {
        let visible = NSRect(x: 0, y: 40, width: 1_440, height: 835)
        let low = FXPopoverAnchorView.cap(anchor: NSRect(x: 100, y: 100, width: 30, height: 20), visible: visible)
        let high = FXPopoverAnchorView.cap(anchor: NSRect(x: 100, y: 800, width: 30, height: 20), visible: visible)

        #expect(low == 731, "a low button: \(low) pt, the 755 pt over it less 24 pt")
        #expect(high == 736, "a high button: \(high) pt, the 760 pt under it less 24 pt")
    }
}
