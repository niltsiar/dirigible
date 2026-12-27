import Foundation
import Testing

@testable import DirigibleCore

/// The `<exportPresets>` element of `session.xml` at `presetSessionVersion` (decision 0080, E4).
struct ExportPresetFileTests {
    /// E4: presets of each format, layout, rate, and loudness read back equal and in their order.
    @Test func twoPresetsReadBackEqual() throws {
        var session = Session(sampleRate: 48_000)
        let options = [
            try PresetOptions(format: .mp3(.k96), layout: .mono, rate: .hz44100, loudness: .podcast),
            try PresetOptions(format: .wav(.bits16), layout: .stereo, rate: .session, loudness: nil),
            try PresetOptions(format: .flac(.bits24), layout: .stereo, rate: .hz48000, loudness: .ebu),
            try PresetOptions(format: .aac(.k256), layout: .mono, rate: .session, loudness: .atsc),
        ]
        for (index, option) in options.enumerated() {
            try session.setExportPreset(ExportPreset(name: PresetName(#"Feed & "Show" \#(index)"#), options: option))
        }

        let read = try Session(xml: try session.checkedData())

        #expect(read == session)
        #expect(read.exportPresets.map(\.options) == options)
        let written = try session.xmlText()
        #expect(written.contains(#"version="\#(presetSessionVersion)""#), "\(written)")
        let first =
            #"<preset name="Feed &amp; &quot;Show&quot; 0" format="mp3" bitRate="96" channels="mono" rate="44100" "#
            + #"loudness="podcast"></preset>"#
        #expect(written.contains(first), "\(written)")
        #expect(written.contains(#"format="wav" bits="16" channels="stereo" rate="session"></preset>"#), "\(written)")
    }

    /// E4: a stored name that is the ID of a built-in reads back: the reader knows no built-in.
    @Test func aStoredPresetWithABuiltInIDReadsBack() throws {
        let session = try ExportPresetTests.stored(
            ExportPresetTests.element("master") + ExportPresetTests.element("Podcast"))

        #expect(ExportPresetTests.names(session) == ["master", "Podcast"])
        #expect(try Session(xml: session.checkedData()) == session)
    }

    /// E4: of two stored presets with one exact name (a hand edit), the reader keeps the first, so
    /// each stored preset has its own `PresetRef`. Two names of one key stay, in their order.
    @Test func aSecondStoredPresetOfOneExactNameIsDropped() throws {
        let wav = #"<preset name="Show" format="wav" bits="16" channels="stereo" rate="session"/>"#
        let session = try ExportPresetTests.stored(
            ExportPresetTests.element("Show") + wav + ExportPresetTests.element("show") + wav)

        #expect(ExportPresetTests.names(session) == ["Show", "show"])
        #expect(session.exportPresets.first?.options == ExportPresetTests.mp3)
        #expect(try Session(xml: session.checkedData()) == session)
    }

    /// `<preset>` with `attributes`, and the name, channels, and rate that `attributes` does not give.
    static func preset(_ attributes: String) -> String {
        let defaults = [#"name="Show""#, #"channels="stereo""#, #"rate="session""#].filter {
            !attributes.contains($0.prefix { $0 != "=" } + "=")
        }
        return "<preset \(defaults.joined(separator: " ")) \(attributes)/>"
    }
}
