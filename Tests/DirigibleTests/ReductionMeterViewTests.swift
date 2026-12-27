import AppKit
import DirigibleCore
import Foundation
import SwiftUI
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
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 1), app: app)
        // Not the output of the Mac that runs the test: the speakers stop each monitored meter.
        model.deviceList = DeviceList(read: { [] })
        return (model, studio)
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

    /// The compressor of each track plays, the de-ess of track t1 is bypassed, and its noise gate is
    /// unused. The device of the tracks is there, so a monitored track is not quiet.
    private func effects() async throws -> (SessionWindow, Studio) {
        let package = try await timelinePackage(in: folder.url, tracks: 2, seconds: 1, device: "duo")
        let (model, studio) = try await timelineModel(package, app: app)
        studio.environment = CountingHAL().environment
        model.deviceList = DeviceList(read: { [] })
        let compressor = TrackCompressor(amount: try .init(50))
        let deess = TrackDeEss(DeEss(hertz: 6_000, decibels: 10), isBypassed: true)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setCompressor(["t1": compressor, "t2": compressor])
            try session.setDeEss(["t1": deess])
        }
        return (model, studio)
    }
}
