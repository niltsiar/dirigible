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
        try studio.edit(ripple: false) { session throws(SessionError) in
            for value in EffectValue.allCases {
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
        }
        let full = try await shown(model, cap: .infinity)
        let capped = try await shown(model, cap: 300)
        let under = try await shown(model, cap: full.height + 100)

        #expect(full.height > 400, "the popover of each effect is \(full.height) pt")
        #expect(capped.height == 300 && capped.scrolls, "over the cap: \(capped)")
        #expect(under.height == full.height && !under.scrolls, "under the cap: \(under), content \(full.height) pt")
        await model.close()
    }

    /// A new track opens with each section folded (criterion C15 of run ui-polish-release-9).
    @Test func aNewTrackHasAShortPopover() async throws {
        let (model, _) = try await model()
        let new = try await shown(model, cap: .infinity)
        #expect(new.height <= 340 && !new.scrolls, "a new track: \(new.height) pt")
        await model.close()
    }

    /// The track name and the main switch stay above the sections (criterion C9 of run
    /// ui-polish-release-9): the sections scroll under them, and the popover keeps the cap.
    @Test func theHeaderStaysAtTheEndOfTheSections() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            for value in EffectValue.allCases {
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
        }
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1", maxHeight: 300))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 2_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        await settle(window)
        host.setFrameSize(host.fittingSize)
        await settle(window)
        let scroll = try #require(Self.views(host).compactMap { $0 as? NSScrollView }.first, "the sections scroll view")
        let document = try #require(scroll.documentView)
        let top = Double(scroll.convert(scroll.bounds, to: host).minY)
        let height = Double(host.fittingSize.height)
        #expect(height == 300 && top >= 30, "a popover of \(height) pt, the sections from \(top) pt")

        // The drawn pixels above the sections, less the divider: the name on the left, the switch at
        // the right edge.
        func drawn() throws -> [Int] {
            drawNow(window)
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = Double(bitmap.pixelsWide) / Double(host.bounds.width)
            let rows = 0..<Int(max(0, top - 6) * scale)
            return [0..<Int(160 * scale), Int(280 * scale)..<bitmap.pixelsWide].map { columns in
                var count = 0
                for y in rows {
                    for x in columns where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { count += 1 }
                }
                return count
            }
        }
        let before = try drawn()
        let end = document.frame.height - scroll.contentView.bounds.height
        try #require(end > 0, "the sections scroll")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(window)
        let after = try drawn()
        #expect(before.allSatisfy { $0 > 0 }, "the header draws: \(before) pixels")
        #expect(after == before, "the header at the end of the sections: \(after), at the start: \(before)")
        window.close()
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
