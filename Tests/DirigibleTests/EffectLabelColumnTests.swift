import AppKit
import Testing

@testable import DirigibleApp

/// The label column of the effects popover (criterion C8 of run ui-polish-release-9).
@MainActor struct EffectLabelColumnTests {
    /// The column holds each label of a slider and of a meter in each language, and it leaves 130 pt or
    /// more for the slider in the popover of 320 pt.
    @Test(arguments: ["de", "en", "es", "fr", "it", "nl", "pt", "pt-PT"])
    func theColumnHoldsEachLabelInEachLanguage(language: String) throws {
        let table = try stringsTable(language)
        let column = EffectLabelColumn.widest { table[$0.rawValue] ?? $0.rawValue }
        let labels = [
            "track.match.amount", "track.eq.low", "track.eq.mid", "track.eq.high", "track.fx.deess.amount",
            "track.fx.deess.frequency", "track.fx.gate.threshold", "track.fx.gate.range",
            "track.fx.compressor.dial", "track.fx.compressor.reduction",
        ]
        for key in labels {
            let label = try #require(table[key])
            let width = NSTextField(labelWithString: label).attributedStringValue.size().width
            #expect(Double(width) <= column, "\(label): \(width) pt in \(column) pt")
        }
        // The padding of 12 pt on each side, the readout of 58 pt, and two spaces of 8 pt.
        let slider = 320 - 24 - 58 - 16 - column
        #expect(slider >= 130, "\(slider) pt for the slider")
    }

    /// Each purpose line of a folded section is one line in each language: the content of 296 pt less
    /// the switch of 18 pt and the space of 8 pt.
    @Test(arguments: ["de", "en", "es", "fr", "it", "nl", "pt", "pt-PT"])
    func eachPurposeLineFitsItsRow(language: String) throws {
        let table = try stringsTable(language)
        let keys = [
            "track.fx.match.line", "track.eq.line", "track.fx.deess.line", "track.fx.gate.line",
            "track.fx.compressor.line",
        ]
        for key in keys {
            let line = try #require(table[key])
            let font = NSFont.systemFont(ofSize: 11)
            let width = (line as NSString).size(withAttributes: [.font: font]).width
            #expect(width <= 270, "\(line): \(width) pt")
        }
    }
}
