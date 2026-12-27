import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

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
        let (model, studio) = try await model()
        try turnOnEachEffect(studio)
        let full = try await shown(model, cap: .infinity)
        let capped = try await shown(model, cap: 300)
        let under = try await shown(model, cap: full.height + 100)

        #expect(full.height > 400, "the popover of each effect is \(full.height) pt")
        #expect(capped.height == 300 && capped.scrolls, "over the cap: \(capped)")
        #expect(under.height == full.height && !under.scrolls, "under the cap: \(under), content \(full.height) pt")
        await model.close()
    }
}
