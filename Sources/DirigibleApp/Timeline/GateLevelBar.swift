import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The level of the track under the Threshold slider, on the scale of its knob: the noise gate opens
/// when the end of the bar passes the center of the knob. The level is the one that the noise gate
/// compares with its threshold (`Studio.gateLevels`). It reads the level only while sound runs through
/// the noise gate, as `ReductionRow` does, and it draws in the gap under the slider, so it changes no
/// size.
struct GateLevelBar: View {
    private static let height = 3.0

    /// The knob width of `EffectSliderView`, and how far its frame goes over each end of the width that
    /// SwiftUI gives it.
    private static let slider: (knob: Double, left: Double, right: Double) = {
        let view = EffectSliderView()
        let knob = (view.cell as? NSSliderCell)?.knobRect(flipped: view.isFlipped).width ?? 0
        return (Double(knob), Double(view.alignmentRectInsets.left), Double(view.alignmentRectInsets.right))
    }()

    let model: SessionWindow
    let track: TrackID
    let plays: Bool

    var body: some View {
        if ReductionRow(model: model, track: track, source: .gate, plays: plays).isLive {
            TimelineView(.periodic(from: .now, by: ReductionRow.interval)) { _ in
                bar(model.studio?.gateLevels[track])
            }
            .frame(height: Self.height)
            .offset(y: Self.height)
            .allowsHitTesting(false)
        }
    }

    private func bar(_ level: Float?) -> some View {
        GeometryReader { box in
            let extent = Self.extent(of: level.map { Double($0) } ?? -.infinity, in: Double(box.size.width))
            Capsule().fill(Color(nsColor: .popoverQuietText))
                .frame(width: extent.width)
                .offset(x: extent.start)
        }
        .accessibilityElement()
        .accessibilityLabel(Text(L10n.trackGateLevelLabel.key))
        .accessibilityValue(Text(verbatim: level.map { L10n.gateThreshold(Int($0.rounded())) } ?? ""))
        .accessibilityHidden(level == nil)
    }

    /// The bar of `level` in dB under a slider that SwiftUI gives `width`: from the center of the knob
    /// at the low end of the scale to its center at `level`.
    static func extent(of level: Double, in width: Double) -> (start: Double, width: Double) {
        let scale = EffectScale.threshold.range
        let (low, high) = (Double(scale.lowerBound), Double(scale.upperBound))
        let fraction = min(max((level - low) / (high - low), 0), 1)
        let travel = width + slider.left + slider.right - slider.knob
        return (slider.knob / 2 - slider.left, fraction * travel)
    }
}
