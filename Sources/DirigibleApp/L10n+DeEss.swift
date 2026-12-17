import Foundation

/// The texts of the De-ess section of the effects popover (decision 0086). `text` gives the value
/// of a key, so a test can read a table.
extension L10n {
    /// "10 dB": the readout and the VoiceOver value of the Amount slider.
    static func deessAmount(_ decibels: Int, locale: Locale = .current, text: (L10n) -> String = { $0.text }) -> String
    {
        String(format: text(.trackVolumeValue), decibels.formatted(.number.locale(locale)))
    }

    /// "6,000 Hz": the readout and the VoiceOver value of the Frequency slider.
    static func deessFrequency(_ hertz: Int, locale: Locale = .current, text: (L10n) -> String = { $0.text }) -> String
    {
        "\(hertz.formatted(.number.locale(locale))) \(text(.inspectorHertz))"
    }
}
