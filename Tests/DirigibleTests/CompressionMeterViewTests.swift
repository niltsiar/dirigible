import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The gain-reduction meter of the Compressor section (record 0084 D7 and D8, criterion C14 b). The
/// on-screen check covers the bar, its alignment with the dial, and VoiceOver.
@Suite(.serialized) @MainActor struct CompressionMeterViewTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// The bar runs from 0 to 20 dB. A value past an end stops at it, and no value is 0.
    @Test func theBarMapsZeroToTwentyDecibels() {
        let fractions = [0, 5, 10, 19.5, 20, 31, -2].map { CompressionMeterReading(decibels: $0).fraction }
        #expect(fractions == [0, 0.25, 0.5, 0.975, 1, 1, 0])
        #expect(CompressionMeterReading(nil, track: "t1") == CompressionMeterReading(decibels: 0))
    }

    /// The meter shows the value of the sound that plays: the Player value of its track in play, and
    /// 0 for a track with no value. A stopped studio with no monitor keeps no Player value.
    @Test func theMeterReadsTheValueOfTheSourceThatPlays() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 1), app: app)
        studio.play.compression = ["t1": 12.5]
        #expect(CompressionMeterReading(studio, track: "t1").decibels == 0, "stopped: no Player value")

        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        #expect(CompressionMeterReading(studio, track: "t1").decibels == 0, "a play start: no value of the last play")
        studio.play.compression = ["t1": 12.5]
        #expect(CompressionMeterReading(studio, track: "t1").decibels == 12.5, "the Player value in play")
        #expect(CompressionMeterReading(studio, track: "t2").decibels == 0, "a track with no value")
        studio.play.playback = .stopped
        await model.close()
    }

    /// The readout and the VoiceOver value are one text: the unit of the volume readout, one
    /// decimal, the number format of the locale.
    @Test func theReadoutHasOneDecimalAndTheUnit() throws {
        let en = try stringsTable("en")
        let value: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let reading = CompressionMeterReading(decibels: 12.5)
        #expect(reading.readout(locale: Locale(identifier: "en_US"), value: value) == "12.5 dB")
        #expect(reading.readout(locale: Locale(identifier: "de_DE"), value: value) == "12,5 dB")
        #expect(
            CompressionMeterReading(decibels: 0).readout(locale: Locale(identifier: "en_US"), value: value) == "0.0 dB")

        let (es, label) = (try stringsTable("es"), L10n.trackCompressorReduction)
        #expect(en[label.rawValue] == "Reduction" && es[label.rawValue] == "Reducción")
    }
}
