import Foundation

/// The texts of the Noise Gate section of the effects popover (decision 0088). `text` gives the
/// value of a key, so a test can read a table.
extension L10n {
    /// "-55 dB": the readout and the VoiceOver value of the Threshold slider.
    static func gateThreshold(_ decibels: Int, locale: Locale = .current, text: (L10n) -> String = { $0.text })
        -> String
    {
        gateRange(decibels, locale: locale, text: text)
    }

    /// "20 dB": the readout and the VoiceOver value of the Range slider.
    static func gateRange(_ decibels: Int, locale: Locale = .current, text: (L10n) -> String = { $0.text }) -> String {
        String(format: text(.trackVolumeValue), decibels.formatted(.number.locale(locale)))
    }
}
