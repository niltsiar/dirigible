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
        #expect(en[label.rawValue] == "Compressor reduction" && es[label.rawValue] == "Reducción (compresor)")
        #expect(en[ReductionSource.gate.label.rawValue] == "Noise gate reduction", "the VoiceOver label of the gate")
    }

    /// A meter runs only while its effect plays and sound runs (criterion C12 of run
    /// ui-polish-release-9): the monitor in each state, or a play that is no take. An effect that is
    /// unused or bypassed does not play.
    @Test func aMeterRunsOnlyWhileItsEffectSounds() {
        let states: [(playing: Bool, monitored: Bool, taking: Bool, runs: Bool)] = [
            (false, false, false, false), (true, false, false, true), (false, true, false, true),
            (true, true, false, true), (false, false, true, false), (true, false, true, false),
            (false, true, true, true), (true, true, true, true),
        ]
        for state in states {
            let (playing, monitored, taking) = (state.playing, state.monitored, state.taking)
            let on = ReductionRow.runs(plays: true, playing: playing, monitored: monitored, taking: taking)
            let off = ReductionRow.runs(plays: false, playing: playing, monitored: monitored, taking: taking)
            #expect(on == state.runs && !off, "playing \(playing), monitored \(monitored), take \(taking)")
        }
    }

    /// A monitored track that plays no monitor sound (a quiet device, or a loopback) runs no meter,
    /// unless it sounds in a play.
    @Test func aMonitorWithNoSoundRunsNoMeter() async throws {
        let (model, studio) = try await model()
        let row = ReductionRow(model: model, track: "t1", source: .compressor, plays: true)
        // No await before the end, so the window sends no listen request of its own.
        (model.listened, studio.listenRequest) = (["t1"], ["t1"])
        let reports: [(report: ListenReport?, live: Bool)] = [(nil, true), (.quiet, false), (.loopback, false)]
        for (report, live) in reports {
            studio.deviceReports["mic"] = report
            model.shown.isRunning = false
            #expect(row.isLive == live, "the monitor, \(String(describing: report))")
            model.shown.isRunning = true
            #expect(row.isLive, "a play, \(String(describing: report))")
        }
        model.shown.isRunning = false
        (model.listened, studio.listenRequest, studio.deviceReports) = ([], [], [:])
        await model.close()
    }

    /// The monitor plays zeros on the built-in speakers (the banner Use Headphones), so a monitored meter
    /// does not run and shows 0.0 dB. A play runs it.
    @Test func aMonitorOnTheSpeakersRunsNoMeter() async throws {
        let (model, studio) = try await model()
        let row = ReductionRow(model: model, track: "t1", source: .compressor, plays: true)
        for speakers in [true, false] {
            let list = DeviceList(read: { [] }, defaults: { AudioDefaults(speakers: speakers) })
            await until("the read of the output") { list.reads > 0 }
            // No await before the end, so the window sends no listen request of its own.
            (model.deviceList, model.listened, studio.listenRequest) = (list, ["t1"], ["t1"])
            model.shown.isRunning = false
            #expect(row.isLive == !speakers, "the monitor, speakers \(speakers)")
            model.shown.isRunning = true
            #expect(row.isLive, "a play, speakers \(speakers)")
            model.shown.isRunning = false
            (model.listened, studio.listenRequest) = ([], [])
        }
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

    /// The effects popover of `track` in a window on screen.
    private func popover(_ model: SessionWindow, _ track: TrackID) async -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: track))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 1_000), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        await passes(window)
        return (window, host)
    }

    private func passes(_ window: NSWindow) async {
        for _ in 0..<20 {
            await runLoopPass()
            window.contentView?.layoutSubtreeIfNeeded()
            drawNow(window)
        }
    }

    /// At rest no Reduction row runs a body. The monitored meter of track t2 is the clock: 15 of its
    /// runs take one second. Input Levels, an armed track, and a take with no monitor play no sound.
    @Test func noMeterBodyRunsAtRest() async throws {
        let (model, studio) = try await effects()
        model.listened = ["t2"]
        let (window, _) = await popover(model, "t1")
        let (other, _) = await popover(model, "t2")
        let clock = MeterID(track: "t2", source: .compressor)
        for take in [false, true] {
            (model.monitoring, model.armed) = (true, ["t1"])
            studio.transport = take ? .recording(take: 1) : .idle
            model.shown.isRunning = take
            await passes(window)
            model.meterRuns = [:]
            await until("one second of the monitored meter") { model.meterRuns[clock, default: 0] >= 15 }
            let rest = model.meterRuns.filter { $0.key.track == "t1" }
            #expect(rest.isEmpty, "take \(take): \(rest)")
        }
        studio.transport = .idle
        window.close()
        other.close()
        await model.close()
    }

    /// In a play, the playhead writes run no body of a bypassed or an unused row. The meter of the
    /// effect that is on runs.
    @Test func noBodyOfABypassedRowRunsInPlay() async throws {
        let (model, studio) = try await effects()
        model.shown.isRunning = true
        studio.play.playback = .playing(Shuttle(direction: .forward, rate: .one))
        let (window, host) = await popover(model, "t1")
        model.meterRuns = [:]
        for tick in 1...30 {
            studio.play.playhead = Frames(tick)
            await runLoopPass()
            host.layoutSubtreeIfNeeded()
            drawNow(window)
        }
        let on = MeterID(track: "t1", source: .compressor)
        await until("the meter of the effect that is on runs") { model.meterRuns[on, default: 0] > 0 }
        let others = model.meterRuns.filter { $0.key != on }
        #expect(others.isEmpty, "rows of effects that do not play: \(others)")
        studio.play.playback = .stopped
        window.close()
        await model.close()
    }
}
