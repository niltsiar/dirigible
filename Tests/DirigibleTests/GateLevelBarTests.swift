import AppKit
import Testing

@testable import DirigibleApp

/// C9 of run sound-preview: the level bar under the Threshold slider has the scale of the knob. The
/// on-screen check covers its place in the popover, its color, and VoiceOver.
@MainActor struct GateLevelBarTests {
    /// The end of the bar is within 0.5 pt of the center of the knob of a slider of 170 pt at the same
    /// dB. A level under the scale gives an empty bar, and one over it the bar of -20 dB.
    @Test func theBarEndsUnderTheKnobOfItsLevel() throws {
        for decibels in [-80, -55, -40, -20] {
            let (slider, _) = EffectSliderTests.slider(.threshold, value: decibels)
            slider.frame.size.width = 170
            try EffectSliderTests.draw(slider)
            let knob = try Double(EffectSliderTests.cell(slider).knobRect(flipped: slider.isFlipped).midX)
            // SwiftUI gives a control the width of its alignment rect.
            let row = slider.alignmentRect(forFrame: slider.bounds)
            let bar = GateLevelBar.extent(of: Double(decibels), in: Double(row.width))
            let end = Double(row.minX) + bar.start + bar.width
            #expect(abs(end - knob) <= 0.5, "\(decibels) dB: the bar ends at \(end), the knob center is at \(knob)")
        }
        let (under, over) = (GateLevelBar.extent(of: -95, in: 170).width, GateLevelBar.extent(of: -5, in: 170).width)
        let full = GateLevelBar.extent(of: -20, in: 170).width
        #expect(under == 0 && over == full && full > 0, "-95 dB gives \(under) pt, and -5 dB \(over) of \(full) pt")
    }
}
