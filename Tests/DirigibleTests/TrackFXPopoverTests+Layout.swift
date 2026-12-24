import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The columns of the effects popover (criterion C8 of run ui-polish-release-9).
extension TrackFXPopoverTests {
    /// Each slider and each meter starts at the same x and ends at the same x, before a readout column
    /// of 58 pt that ends at the edge of the content. Each meter is full here, so its orange bar shows
    /// both ends.
    @Test func eachSliderStartsAtOneX() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            for value in EffectValue.allCases {
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
        }
        model.shown.isRunning = true
        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        studio.play.compression = ["t1": 20]
        studio.play.deess = ["t1": 40]
        studio.play.gate = ["t1": 20]
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 1_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        await settle(window)
        drawNow(window)

        let sliders = Self.views(host).compactMap { $0 as? EffectSliderView }
        try #require(sliders.count == 9, "\(sliders.count) sliders: Match, EQ, De-ess, Noise Gate, and Compressor")
        // From the padding of 12 pt, the label column, and the space of 8 pt, to 320 pt less the padding,
        // the readout of 58 pt, and the space.
        let (left, right) = (12 + EffectLabelColumn.width + 8, 242.0)
        for slider in sliders {
            // The drawn track: the frame of an `NSSlider` is wider than its track.
            try EffectSliderTests.draw(slider)
            let track = try slider.convert(EffectSliderTests.cell(slider).bar, to: host)
            let (start, end) = (Double(track.minX), Double(track.maxX))
            let name = slider.accessibilityLabel() ?? "no label"
            #expect(abs(start - left) < 1, "\(name): the track starts at \(start), not at \(left)")
            #expect(abs(end - right) < 1, "\(name): the track ends at \(end), not at \(right)")
        }

        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = Double(bitmap.pixelsWide) / Double(host.bounds.width)
        func isOrange(_ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent > 0.8 && (0.4...0.75).contains(color.greenComponent) && color.blueComponent < 0.35
        }
        // Only the columns near the sliders: a read of each pixel is slow.
        let near = Int((left - 6) * scale)..<Int((right + 6) * scale)
        var bars: [(left: Double, right: Double)] = []
        var inBar = false
        for y in 0..<bitmap.pixelsHigh {
            let columns = near.filter { isOrange($0, y) }
            defer { inBar = !columns.isEmpty }
            guard let first = columns.first, let last = columns.last else { continue }
            let (start, end) = (Double(first) / scale, Double(last + 1) / scale)
            if inBar, let bar = bars.popLast() {
                bars.append((min(bar.left, start), max(bar.right, end)))
            } else {
                bars.append((start, end))
            }
        }
        #expect(bars.count == 3, "the meters of the De-ess, the Noise Gate, and the Compressor: \(bars)")
        for bar in bars {
            #expect(abs(bar.left - left) <= 1.5, "a meter starts at \(bar.left), not at \(left)")
            #expect(abs(bar.right - right) <= 1.5, "a meter ends at \(bar.right), not at \(right)")
        }
        studio.play.playback = .stopped
        window.close()
        await model.close()
    }

    /// Frequency and Range show in their sections with no Details (criterion C11).
    @Test func frequencyAndRangeShowInTheirSections() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            for value in EffectValue.allCases {
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
        }
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 1_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        await settle(window)

        let labels = Self.views(host).compactMap { ($0 as? EffectSliderView)?.accessibilityLabel() }

        let wanted = [L10n.trackDeEssFrequencyLabel.text, L10n.trackGateRangeLabel.text]
        let shown = wanted.filter { labels.contains($0) }
        #expect(shown == wanted, "\(labels)")
        window.close()
        await model.close()
    }

    /// A section that is off keeps the room of its Reduction row, so its switch moves nothing: the
    /// popover has one height on, bypassed, on again, and with the meters in play.
    @Test func theSwitchOfAnOpenSectionMovesNothing() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            for value in EffectValue.allCases {
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
        }
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 1_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func height() async -> Double {
            await settle(window)
            return host.fittingSize.height
        }

        let on = await height()
        model.toggleFXBypass("t1")
        let bypassed = await height()
        model.toggleFXBypass("t1")
        let again = await height()
        model.shown.isRunning = true
        let running = await height()

        #expect(bypassed == on && again == on && running == on, "\(on), \(bypassed), \(again), \(running) pt")
        window.close()
        await model.close()
    }
}
