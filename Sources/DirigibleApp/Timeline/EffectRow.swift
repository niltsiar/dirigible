import AppKit
import SwiftUI

/// One value of an effect of the popover: the label, the slider, and the readout. The labels of all
/// sections make one column, so each slider starts at the same x.
struct EffectRow: View {
    /// The width of the readout column, for the sliders and the meters.
    static let readoutWidth = 58.0
    let title: String
    let slider: EffectSlider
    /// Draws in the gap under the slider.
    var level: GateLevelBar?

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: title).lineLimit(1).frame(width: EffectLabelColumn.width, alignment: .leading)
            slider.overlay(alignment: .bottom) { level }
            Text(verbatim: slider.text(slider.drag ?? slider.value)).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(Color(nsColor: .popoverQuietText))
                .frame(width: Self.readoutWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// The text color of the body of a section: the quiet color while its effect does not play.
    func effectText(plays: Bool) -> some View {
        foregroundStyle(Color(nsColor: plays ? .labelColor : .popoverQuietText))
    }
}

/// The label column of the popover: as wide as the widest label in the language of the app.
enum EffectLabelColumn {
    /// The labels of the sliders and of the meters.
    static let labels: [L10n] = [
        .trackMatchAmount, .trackEQLow, .trackEQMid, .trackEQHigh, .trackDeEssAmount, .trackDeEssFrequency,
        .trackGateThreshold, .trackGateRange, .trackCompressorDial, .trackCompressorReduction,
    ]

    /// Measured once for each launch: a new language needs a restart.
    static let width = widest { $0.text }

    /// `text` gives the value of a key, so a test can read a table.
    static func widest(text: (L10n) -> String) -> Double {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widths = labels.map { Double((text($0) as NSString).size(withAttributes: [.font: font]).width) }
        return (widths.max() ?? 0).rounded(.up)
    }
}
