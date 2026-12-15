import DirigibleCore
import Foundation

/// The texts of the Compressor section of the effects popover (decision 0084 D7). `text` gives the
/// value of a key, so a test can read a table.
extension L10n {
    /// "50 of 100": the VoiceOver value of the dial. The dial shows no unit.
    static func compressorValue(
        _ amount: TrackCompressor.Amount, text: (L10n) -> String = { $0.text }
    ) -> String {
        String(format: text(.trackCompressorValue), amount.value)
    }
}
