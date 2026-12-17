import DirigibleAudio
import DirigibleCore
import SwiftUI

/// What the Reduction meter of the De-ess section shows (decision 0086): the largest cut in dB of
/// the sound that plays, on a bar of 0 to 40 dB, the largest cut that the Amount slider sets.
struct DeEssMeterReading: Equatable {
    static let range = 0.0...40.0
    let decibels: Double

    init(decibels: Double) {
        self.decibels = min(max(decibels, Self.range.lowerBound), Self.range.upperBound)
    }

    /// The value of `Studio.deessReductions`, which chooses the source: the Player in play, else the
    /// record monitor. A track with no value, or no studio, gives 0.
    @MainActor init(_ studio: Studio?, track: TrackID) {
        self.init(decibels: Double(studio?.deessReductions[track] ?? 0))
    }

    /// The share of the bar that is full, 0 to 1.
    var fraction: Double { decibels / Self.range.upperBound }

    /// "3.2 dB", in the number format of `locale`. The VoiceOver value is the same text.
    func readout(locale: Locale, value: (L10n) -> String) -> String {
        String(
            format: value(.trackVolumeValue),
            decibels.formatted(.number.precision(.fractionLength(1)).locale(locale)))
    }
}

/// The meter bar of the De-ess section, as `CompressionMeterBar`. It reads the cut 15 times a
/// second while it shows, so a closed popover costs no work.
struct DeEssMeterBar: View {
    let model: SessionWindow
    let track: TrackID

    var body: some View {
        TimelineView(.periodic(from: .now, by: CompressionMeterBar.interval)) { _ in
            let reading = DeEssMeterReading(model.studio, track: track)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.orange).frame(width: box.size.width * reading.fraction)
                }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel(Text(L10n.trackDeEssReductionLabel.key))
            .accessibilityValue(Text(verbatim: reading.readout(locale: .current, value: { $0.text })))
        }
    }
}

/// The dB value of the meter, in the readout column of the section.
struct DeEssMeterReadout: View {
    let model: SessionWindow
    let track: TrackID

    var body: some View {
        TimelineView(.periodic(from: .now, by: CompressionMeterBar.interval)) { _ in
            let reading = DeEssMeterReading(model.studio, track: track)
            Text(verbatim: reading.readout(locale: .current, value: { $0.text }))
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: DeEssSection.readoutWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
