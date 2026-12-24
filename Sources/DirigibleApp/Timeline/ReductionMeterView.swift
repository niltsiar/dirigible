import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The sound stage that a Reduction meter reads (decisions 0084 D8, 0086, 0088 D8): its scale in dB,
/// its VoiceOver label, and its value of `Studio`.
enum ReductionSource: Equatable {
    case compressor, deess, gate

    /// The bar runs over this scale: the largest reduction that the stage sets.
    var scale: ClosedRange<Double> {
        switch self {
        case .compressor, .gate: 0...20
        case .deess: 0...40
        }
    }

    var label: L10n {
        switch self {
        case .compressor: .trackCompressorReduction
        case .deess: .trackDeEssReductionLabel
        case .gate: .trackGateReductionLabel
        }
    }

    /// The value in dB of the sound that plays: `Studio.compression`, `Studio.deessReductions`, or
    /// `Studio.gateReductions`, which choose the source (the Player in play, else the record
    /// monitor). A track with no value, or no studio, gives 0.
    @MainActor func decibels(_ studio: Studio?, track: TrackID) -> Double {
        switch self {
        case .compressor: Double(studio?.compression[track] ?? 0)
        case .deess: Double(studio?.deessReductions[track] ?? 0)
        case .gate: Double(studio?.gateReductions[track] ?? 0)
        }
    }
}

/// What a Reduction meter shows: the reduction in dB of the sound that plays, on the bar of its
/// source.
struct ReductionMeterReading: Equatable {
    let source: ReductionSource
    let decibels: Double

    init(decibels: Double, source: ReductionSource) {
        self.source = source
        self.decibels = min(max(decibels, source.scale.lowerBound), source.scale.upperBound)
    }

    @MainActor init(_ studio: Studio?, track: TrackID, source: ReductionSource) {
        self.init(decibels: source.decibels(studio, track: track), source: source)
    }

    /// The share of the bar that is full, 0 to 1.
    var fraction: Double { decibels / source.scale.upperBound }

    /// "3.2 dB", in the number format of `locale`. The VoiceOver value is the same text.
    func readout(locale: Locale, value: (L10n) -> String) -> String {
        String(
            format: value(.trackVolumeValue),
            decibels.formatted(.number.precision(.fractionLength(1)).locale(locale)))
    }
}

/// The Reduction row of a section, in the columns of `EffectRow`.
struct ReductionRow: View {
    let model: SessionWindow
    let track: TrackID
    let source: ReductionSource

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.trackCompressorReduction.key).lineLimit(1)
                .frame(width: EffectLabelColumn.width, alignment: .leading)
            ReductionMeterBar(model: model, track: track, source: source)
            ReductionMeterReadout(model: model, track: track, source: source)
        }
    }
}

/// The meter bar of a Reduction row. It reads the reduction 15 times a second while it shows, so a
/// closed popover costs no work.
struct ReductionMeterBar: View {
    static let interval = 1.0 / 15

    let model: SessionWindow
    let track: TrackID
    let source: ReductionSource

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.interval)) { _ in
            let reading = ReductionMeterReading(model.studio, track: track, source: source)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.orange).frame(width: box.size.width * reading.fraction)
                }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel(Text(source.label.key))
            .accessibilityValue(Text(verbatim: reading.readout(locale: .current, value: { $0.text })))
        }
    }
}

/// The dB value of the meter, in the readout column of the section.
struct ReductionMeterReadout: View {
    let model: SessionWindow
    let track: TrackID
    let source: ReductionSource

    var body: some View {
        TimelineView(.periodic(from: .now, by: ReductionMeterBar.interval)) { _ in
            let reading = ReductionMeterReading(model.studio, track: track, source: source)
            Text(verbatim: reading.readout(locale: .current, value: { $0.text }))
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: EffectRow.readoutWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
