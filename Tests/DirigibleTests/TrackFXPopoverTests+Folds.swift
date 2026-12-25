import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp

/// The folded sections of the effects popover (criteria C13 and C14 of run ui-polish-release-9).
extension TrackFXPopoverTests {
    /// The popover of track `t1` in a window.
    func hosted(_ model: SessionWindow, onScreen: Bool = false) async -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 1_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        if onScreen { window.orderFront(nil) }
        await settle(window)
        return (window, host)
    }

    func sliderLabels(_ host: NSView) -> Set<String> {
        Set(Self.views(host).compactMap { ($0 as? EffectSliderView)?.accessibilityLabel() })
    }

    /// A used effect shows its sliders, also a bypassed one, and an unused one shows none. An edit
    /// under the open popover that makes an effect used unfolds it, and an effect that becomes
    /// unused stays unfolded.
    @Test func theOpenPopoverUnfoldsTheUsedEffects() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setDeEss(["t1": cut(10, bypassed: true)])
        }
        let deess: Set<String> = [EffectValue.deessAmount.label, EffectValue.frequency.label]
        let gains = Set([EQBand.low, .mid, .high].map { L10n.eqLabel(.trackEQGainLabel, L10n.eqBand($0)) })

        let (window, host) = await hosted(model)
        #expect(sliderLabels(host) == deess, "at the open")

        model.applyEQPreset(.voice, track: "t1")
        await settle(window)
        #expect(sliderLabels(host) == deess.union(gains), "a preset makes the EQ used")

        model.applyEQPreset(.flat, track: "t1")
        await settle(window)
        #expect(sliderLabels(host) == deess.union(gains), "the unused EQ stays unfolded")
        window.close()
        await model.close()
    }
}
