import AppKit
import DirigibleCore
import SwiftUI

/// The items of the record-over chip (decisions 0016, 0017).
enum RecordOverAction: Equatable {
    case goToEnd, showClip
    case turnOffRecord(TrackID)
}

/// The ruler band over the track headers: the record-over warning as a chip, and the range readout of
/// the waveform zoom in its own slot at the trailing end. The lanes do not move, and no ruler time
/// is under it. The chip is a pull-down menu: the detail text, Go to End, Show Clip, and Turn Off
/// Record for each track of the warning. A take has no such warning, so the pill of a take over a range
/// is in the same place. A play tick changes no value that the body reads.
struct RecordOverChip: View {
    /// The space between the chip and the edge of the header corner, in points.
    static let inset = 4.0

    /// The warning symbol: a systemOrange triangle with a black mark. A pull-down button draws a
    /// template image in the label color and ignores `foregroundStyle`, so the colors are in the image.
    private static let symbol: NSImage = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            .applying(.init(paletteColors: [.black, .systemOrange]))
        return NSImage(systemSymbolName: WindowBanner.Kind.warning.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) ?? NSImage()
    }()

    let model: SessionWindow

    var body: some View {
        let _ = model.countBody()
        HStack(spacing: 0) {
            chip(model.shown.recordOver)
            WaveformReadout(model: model)
        }
        .frame(width: TrackHeaderRuler.columnWidth(for: model.headerWidth), height: TimelineRuler.thickness)
    }

    @ViewBuilder private func chip(_ warning: RecordOverWarning) -> some View {
        if !warning.isEmpty {
            let _ = model.countOverlay()
            Menu {
                Button(warning.detail) {}.disabled(true)
                Divider()
                Button(L10n.menuTransportEnd.key) { model.recordOver(.goToEnd) }
                Button(L10n.recordOverShow.key) { model.recordOver(.showClip) }
                ForEach(warning.reached, id: \.track) { reached in
                    Button(L10n.recordOverDisarm.format(reached.name)) {
                        model.recordOver(.turnOffRecord(reached.track))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(nsImage: Self.symbol)
                    Text(L10n.recordOverChip.key).foregroundStyle(.primary).lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .systemOrange).opacity(0.12), in: .rect(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help(Text(verbatim: warning.detail))
            .accessibilityLabel(Text(verbatim: warning.detail))
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: TimelineRuler.thickness)
        } else if let clock = model.takePillClock(in: .headers) {
            TakePill(model: model, clock: clock, place: .headers)
                .padding(.horizontal, Self.inset).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Spacer(minLength: 0)
        }
    }
}
