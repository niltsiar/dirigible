import DirigibleCore
import Foundation

/// The texts of the EQ section of the effects popover (decision 0083 D7). `text` gives the value of
/// a key, so a test can read a table.
extension L10n {
    static func eqBand(_ band: EQBand, text: (L10n) -> String = { $0.text }) -> String {
        switch band {
        case .low: text(.trackEQLow)
        case .mid: text(.trackEQMid)
        case .high: text(.trackEQHigh)
        }
    }

    static func eqPreset(_ preset: TrackEQ.Preset, text: (L10n) -> String = { $0.text }) -> String {
        switch preset {
        case .flat: text(.trackEQPresetFlat)
        case .voice: text(.trackEQPresetVoice)
        case .phone: text(.trackEQPresetPhone)
        case .warm: text(.trackEQPresetWarm)
        }
    }

    /// The VoiceOver label of a control of one row: "Low gain", "Low cut frequency", "Mid Q".
    static func eqLabel(_ key: L10n, _ row: String, text: (L10n) -> String = { $0.text }) -> String {
        String(format: text(key), row)
    }

    /// "+2.0 dB": the readout and the VoiceOver value of a gain slider.
    static func eqGain(
        _ gain: TrackEQ.Gain, locale: Locale = .current, text: (L10n) -> String = { $0.text }
    ) -> String {
        matchDecibels(gain.decibels, locale: locale, text: text)
    }
}
