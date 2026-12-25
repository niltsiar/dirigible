import AppKit
import Testing

@testable import DirigibleApp

/// The volume text of a header row (criterion C22 of run ui-polish-release-9).
extension TrackFaderTests {
    /// The color of the readout at `dB`.
    private func readoutColor(_ dB: Double) throws -> NSColor {
        let view = TrackFaderView()
        view.slider.show(dB)
        return try #require(view.readout.textColor)
    }

    /// The contrast of `text` on a header row of `style` over the window background in `appearance`.
    private func ratio(of text: NSColor, on style: HeaderRowStyle, _ appearance: NSAppearance) -> Double {
        var (row, drawn): (UInt32, UInt32) = (0, 0)
        appearance.performAsCurrentDrawingAppearance {
            row = LineContrastTests.pixel(NSColor.windowBackgroundColor.cgColor, over: 0xFF00_0000)
            if let fill = style.fill { row = LineContrastTests.pixel(fill.cgColor, over: row) }
            drawn = LineContrastTests.pixel(text.cgColor, over: row)
        }
        return contrast(drawn, row)
    }

    /// The text of 0 dB and of a changed volume has 4.5:1 or more on each row, in both modes, and
    /// the two keep different colors.
    @Test func theVolumeTextReadsInBothModes() throws {
        let rows: [(name: String, style: HeaderRowStyle)] = [
            ("plain", HeaderRowStyle(selected: false, emphasized: true)),
            ("selected in the key window", HeaderRowStyle(selected: true, emphasized: true)),
            ("selected in another window", HeaderRowStyle(selected: true, emphasized: false)),
        ]
        let (rest, changed) = (try readoutColor(0), try readoutColor(-6))
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            for row in rows {
                for (dB, color) in [(0, rest), (-6, changed)] {
                    let value = ratio(of: color, on: row.style, appearance)
                    #expect(value >= 4.5, "\(name.rawValue), \(row.name), \(dB) dB: \(value)")
                }
            }
        }
        #expect(rest != changed, "0 dB reads at a glance")
    }
}
