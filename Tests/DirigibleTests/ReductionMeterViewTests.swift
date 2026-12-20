import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Reduction meter that the Compressor, De-ess, and Noise Gate sections share (record 0084 D7 and
/// D8, 0086, 0088).
/// The on-screen check covers the bar, its alignment with the slider, and VoiceOver.
@Suite(.serialized) @MainActor struct ReductionMeterViewTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func model() async throws -> (SessionWindow, Studio) {
        try await timelineModel(try await timelinePackage(in: folder.url, tracks: 2, seconds: 1), app: app)
    }

    /// The compressor and noise gate bars run from 0 to 20 dB and the de-ess bar from 0 to 40 dB. A
    /// value past an end stops at it, and no value is 0.
    @Test func theBarMapsEachSourceOnItsScale() {
        let compressor = [0, 5, 10, 19.5, 20, 31, -2].map {
            ReductionMeterReading(decibels: $0, source: .compressor).fraction
        }
        #expect(compressor == [0, 0.25, 0.5, 0.975, 1, 1, 0])
        let deess = [0, 10, 20, 39, 40, 55, -2].map { ReductionMeterReading(decibels: $0, source: .deess).fraction }
        #expect(deess == [0, 0.25, 0.5, 0.975, 1, 1, 0])
        let gate = [0, 5, 10, 19.5, 20, 31, -2].map { ReductionMeterReading(decibels: $0, source: .gate).fraction }
        #expect(gate == [0, 0.25, 0.5, 0.975, 1, 1, 0])
        for source in [ReductionSource.compressor, .deess, .gate] {
            #expect(ReductionMeterReading(nil, track: "t1", source: source) == .init(decibels: 0, source: source))
        }
    }

    /// The meter shows the value of the sound that plays: the Player value of its track in play, and
    /// 0 for a track with no value. A stopped studio with no monitor keeps no Player value. Each
    /// source reads its own value: the compressor value is not the cut.
    @Test func theMeterReadsTheValueOfTheSourceThatPlays() async throws {
        let (model, studio) = try await model()
        func decibels(_ track: TrackID, _ source: ReductionSource) -> Double {
            ReductionMeterReading(studio, track: track, source: source).decibels
        }
        studio.play.compression = ["t1": 12.5]
        studio.play.deess = ["t1": 17.5]
        studio.play.gate = ["t1": 6.5]
        #expect(decibels("t1", .compressor) == 0 && decibels("t1", .deess) == 0, "stopped: no Player value")
        #expect(decibels("t1", .gate) == 0, "stopped: no Player value of the noise gate")

        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        #expect(decibels("t1", .compressor) == 0, "a play start: no value of the last play")
        studio.play.compression = ["t1": 12.5]
        studio.play.deess = ["t1": 17.5]
        studio.play.gate = ["t1": 6.5]
        #expect(decibels("t1", .compressor) == 12.5, "the Player value in play")
        #expect(decibels("t1", .deess) == 17.5, "the cut is not the compressor value")
        #expect(decibels("t1", .gate) == 6.5, "the noise gate cut is its own value")
        #expect(decibels("t2", .compressor) == 0 && decibels("t2", .deess) == 0, "a track with no value")
        #expect(decibels("t2", .gate) == 0, "a track with no noise gate value")
        studio.play.compression = ["t2": 9]
        studio.play.deess = ["t2": 9]
        #expect(decibels("t2", .gate) == 0, "the other values are not the noise gate cut")
        studio.play.playback = .stopped
        await model.close()
    }

    /// The readout and the VoiceOver value are one text: the unit of the volume readout, one
    /// decimal, the number format of the locale. Each source has its label in the tables.
    @Test func theReadoutHasOneDecimalAndTheUnit() throws {
        let en = try stringsTable("en")
        let value: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let reading = ReductionMeterReading(decibels: 12.5, source: .compressor)
        #expect(reading.readout(locale: Locale(identifier: "en_US"), value: value) == "12.5 dB")
        #expect(reading.readout(locale: Locale(identifier: "de_DE"), value: value) == "12,5 dB")
        let zero = ReductionMeterReading(decibels: 0, source: .compressor)
        #expect(zero.readout(locale: Locale(identifier: "en_US"), value: value) == "0.0 dB")
        let cut = ReductionMeterReading(decibels: 17.5, source: .deess)
        #expect(cut.readout(locale: Locale(identifier: "en_US"), value: value) == "17.5 dB")
        #expect(cut.readout(locale: Locale(identifier: "de_DE"), value: value) == "17,5 dB")

        let gateCut = ReductionMeterReading(decibels: 6.5, source: .gate)
        #expect(gateCut.readout(locale: Locale(identifier: "en_US"), value: value) == "6.5 dB")

        let (es, label) = (try stringsTable("es"), ReductionSource.compressor.label)
        #expect(en[label.rawValue] == "Reduction" && es[label.rawValue] == "Reducción")
        #expect(en[ReductionSource.gate.label.rawValue] == "Noise gate reduction", "the VoiceOver label of the gate")
    }
}
