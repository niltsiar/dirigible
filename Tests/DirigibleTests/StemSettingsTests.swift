import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// The accessory of the stem save panel (decision 0078): its own remembered values that start from
/// the export values, the role titles of the app language, and the folder name limit.
@MainActor struct StemSettingsTests {
    @Test func theAccessoryKeepsItsOwnDefaults() {
        let preferences = TemporaryDefaults()
        let defaults = preferences.defaults
        let fresh = StemSettings(defaults: defaults)
        #expect(fresh.options == StemOptions(format: .wav(.bits24), layout: .stereo, rate: .session))
        #expect(fresh.grouping == .track, "a new panel groups by track")

        defaults.set("mp3", forKey: "export.format")
        defaults.set(16, forKey: "export.bits")
        defaults.set("mono", forKey: "export.channels")
        defaults.set("48000", forKey: "export.rate")
        let started = StemSettings(defaults: defaults)
        #expect(
            started.options == StemOptions(format: .wav(.bits16), layout: .mono, rate: .hz48000),
            "the values start from the export values, and an MP3 export format gives WAV")
        defaults.set("flac", forKey: "export.format")
        #expect(StemSettings(defaults: defaults).options.format == .flac(.bits16), "a FLAC export format gives FLAC")

        started.format = .flac
        started.bits = .bits24
        started.layout = .stereo
        started.rate = .hz44100
        started.grouping = .role
        #expect(defaults.string(forKey: "export.format") == "flac", "the export values do not change")
        #expect(defaults.integer(forKey: "export.bits") == 16)
        #expect(defaults.string(forKey: "export.channels") == "mono")
        #expect(defaults.string(forKey: "export.rate") == "48000")
        defaults.set("wav", forKey: "export.format")
        let again = StemSettings(defaults: defaults)
        #expect(again.options == StemOptions(format: .flac(.bits24), layout: .stereo, rate: .hz44100))
        #expect(again.grouping == .role, "the next panel shows its own values")
    }
}
