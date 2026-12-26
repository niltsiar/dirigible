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
        case .compressor: .trackCompressorReductionLabel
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

/// The Reduction row of one section of one track.
struct MeterID: Hashable {
    let track: TrackID
    let source: ReductionSource
}

extension SessionWindow {
    /// Counts a body run of a Reduction row or of its `TimelineView`, for the tests.
    func countMeterRun(_ track: TrackID, _ source: ReductionSource) {
        meterRuns[MeterID(track: track, source: source), default: 0] += 1
    }
}

/// The Reduction row of a section, in the columns of `EffectRow`. While its effect does not play, it
/// is blank and keeps its room, so the power switch moves no control. It reads the reduction 15
/// times a second only while sound runs through the effect (`runs`), so a popover at rest costs no
/// work. Else it shows 0.0 dB.
struct ReductionRow: View {
    static let interval = 1.0 / 15

    let model: SessionWindow
    let track: TrackID
    let source: ReductionSource
    let plays: Bool

    /// Sound runs through an effect that plays: the monitor plays the input of the track, or a play
    /// runs that is no take (decision 0084 D8). `playing` is true in a take too.
    static func runs(plays: Bool, playing: Bool, monitored: Bool, taking: Bool) -> Bool {
        plays && (monitored || (playing && !taking))
    }

    /// A listened track with a quiet device or a loopback plays no monitor sound, and no track does on
    /// the built-in speakers. No read of `Studio.playback` here (decision 0023).
    var isLive: Bool {
        let monitored =
            model.listened.contains(track) && model.studio?.quietListens.contains(track) != true
            && model.studio?.loopbackListens.contains(track) != true && !model.deviceList.defaults.speakers
        return Self.runs(plays: plays, playing: model.shown.isRunning, monitored: monitored, taking: model.canStop)
    }

    var body: some View {
        let _ = model.countMeterRun(track, source)
        Group {
            if isLive {
                TimelineView(.periodic(from: .now, by: Self.interval)) { _ in
                    let _ = model.countMeterRun(track, source)
                    meter(ReductionMeterReading(model.studio, track: track, source: source))
                }
            } else {
                meter(ReductionMeterReading(decibels: 0, source: source))
            }
        }
        .opacity(plays ? 1 : 0)
        .accessibilityHidden(!plays)
    }

    private func meter(_ reading: ReductionMeterReading) -> some View {
        let value = reading.readout(locale: .current, value: { $0.text })
        return HStack(spacing: 8) {
            Text(L10n.trackCompressorReduction.key).lineLimit(1)
                .frame(width: EffectLabelColumn.width, alignment: .leading)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.orange).frame(width: box.size.width * reading.fraction)
                }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel(Text(source.label.key))
            .accessibilityValue(Text(verbatim: value))
            Text(verbatim: value)
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(Color(nsColor: .popoverQuietText))
                .frame(width: EffectRow.readoutWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(height: EffectSliderView.height)
    }
}
