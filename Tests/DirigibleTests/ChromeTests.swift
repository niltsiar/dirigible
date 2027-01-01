import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The chrome loop on a real session window (ui-shell criteria A9, A17 part, A19 to A21): the
/// item states, the push-on buttons, the time display, and no SwiftUI body during a play.
@Suite(.serialized) @MainActor struct ChromeTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()
    static let forward = Playback.playing(Shuttle(direction: .forward, rate: .one))

    init() throws {
        folder = try TemporaryFolder()
        // The "prefer tabs" preference of the Mac is a shared resource (the tdd skill).
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// A window of `tracks` tracks on channel 1 of `duo`, each with a clip of `seconds` of silence,
    /// with the counting HAL and the offline Player, after the toolbar has its items.
    func open(tracks: Int = 1, seconds: Int = 10) async throws -> (SessionWindow, Studio, SessionChrome) {
        let url = try await timelinePackage(
            in: folder.url, tracks: tracks, seconds: seconds, audio: true, device: "duo")
        let model = await app.open(url)
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment = hal.environment
        let chrome = try #require(model.chrome)
        await until("the toolbar has its items") { chrome.time != nil }
        return (model, studio, chrome)
    }

    func item(_ id: ToolbarItemID, _ chrome: SessionChrome) throws -> NSToolbarItem {
        try #require(chrome.toolbar.items.first { $0.itemIdentifier == id.identifier }, "\(id)")
    }

    func button(_ id: ToolbarItemID, _ chrome: SessionChrome) throws -> NSButton {
        try #require(try item(id, chrome).view as? NSButton, "\(id)")
    }

    /// The enabled items and the push-on items that are on, as the toolbar shows them.
    func shown(_ chrome: SessionChrome) -> (enabled: Set<ToolbarItemID>, on: Set<ToolbarItemID>) {
        var enabled: Set<ToolbarItemID> = []
        var on: Set<ToolbarItemID> = []
        for item in chrome.toolbar.items {
            guard let id = ToolbarItemID(rawValue: item.itemIdentifier.rawValue), id != .time else { continue }
            if item.isEnabled { enabled.insert(id) }
            if (item.view as? NSButton)?.state == .on { on.insert(id) }
        }
        return (enabled, on)
    }

    /// Waits (5 s) until the toolbar shows `enabled` and `on` for the items of `ids`, then expects it.
    func expectShown(
        _ chrome: SessionChrome, _ phase: String, ids: Set<ToolbarItemID>, enabled: Set<ToolbarItemID>,
        on: Set<ToolbarItemID>
    ) async {
        let matches = {
            let now = shown(chrome)
            return now.enabled.intersection(ids) == enabled && now.on.intersection(ids) == on
        }
        await until("\(phase): the toolbar follows") { matches() }
        let now = shown(chrome)
        #expect(now.enabled.intersection(ids) == enabled, "\(phase): enabled")
        #expect(now.on.intersection(ids) == on, "\(phase): on")
    }

    // MARK: A9

    /// During a take the zoom items stay on, as the View menu and the gestures (beta B1.1): a zoom
    /// changes no session data. The edit items and Go to Start stay off.
    @Test func theItemsFollowTheWindowState() async throws {
        let (model, studio, chrome) = try await open()
        // C22: the inspector changes no session data, so it stays on during a take too.
        let zoom: Set<ToolbarItemID> = [.zoomOut, .zoomIn, .zoomToSession, .inspector, .index]
        let ids = zoom.union([.record, .stop, .play, .monitor, .addTrack, .split, .delete])
        let idle = zoom.union([.record, .play, .monitor, .addTrack, .split, .delete])
        await expectShown(chrome, "idle", ids: ids, enabled: idle, on: [])

        model.monitoring = true
        await expectShown(chrome, "monitor", ids: ids, enabled: idle, on: [.monitor])
        model.monitoring = false
        await expectShown(chrome, "monitor off", ids: ids, enabled: idle, on: [])

        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        await expectShown(chrome, "play", ids: ids, enabled: idle.union([.stop]), on: [.play])
        await studio.perform(.playStop)
        await expectShown(chrome, "play stopped", ids: ids, enabled: idle, on: [])

        await model.record()
        await expectShown(chrome, "take", ids: ids, enabled: zoom.union([.record, .stop, .monitor]), on: [.record])
        #expect(!ChromeState(model: model).enabled.contains(.start), "Go to Start is on during the take")
        await hal.feed(seconds: 0.2)
        await model.stop()
        await until("the finalize ends") { studio.transport == .idle }
        await expectShown(chrome, "after the take", ids: ids, enabled: idle, on: [])

        // A play that ends at the session end: no user event, the poll ends it.
        await studio.perform(.seek(.frame(studio.session.end - 2_400)))
        await studio.perform(.playStop)
        await expectShown(chrome, "play to the end", ids: ids, enabled: idle.union([.stop]), on: [.play])
        _ = await studio.renderOffline(frames: 9_600)
        // Play stays on while the play runs, and goes off only after the playback stops.
        var playOnWhilePlaying = true
        await until("the play ends at the session end") {
            guard studio.playback != .stopped else { return true }
            playOnWhilePlaying = playOnWhilePlaying && shown(chrome).on.contains(.play)
            return false
        }
        #expect(playOnWhilePlaying, "Play went off before the play ended")
        await until("Play goes off after the play ends, with no user event") { !shown(chrome).on.contains(.play) }
        #expect(!shown(chrome).enabled.contains(.stop), "Stop is on after the end")
        await model.close()
    }

    /// Plan gate 2 item 1: an enabled Record whose start the access refuses. The click flips the
    /// button before its action; the action runs and Record stays off, with no loop turn.
    @Test(.tags(.goodTest)) func aRefusedRecordClickLeavesRecordOff() async throws {
        let (model, studio, chrome) = try await open()
        studio.environment.microphoneAccess = { .denied }
        let record = try button(.record, chrome)
        await until("Record is enabled") { record.isEnabled }
        try #require(record.isEnabled)

        record.performClick(nil)

        #expect(record.state == .off, "Record is lit")
        await until("the Record action runs") { model.alert == .microphone(.denied) }
        #expect(record.state == .off, "Record is lit after the refusal")
        #expect(studio.transport == .idle)
        await model.close()
    }

    /// A Record click during a take does nothing: Record stays on, with no loop turn.
    @Test func aRecordClickDuringATakeLeavesRecordOn() async throws {
        let (model, studio, chrome) = try await open()
        let record = try button(.record, chrome)
        await model.record()
        await until("Record is on during the take") { record.state == .on }
        let turns = chrome.turns

        record.performClick(nil)

        #expect(chrome.turns == turns, "a loop turn ran")
        #expect(record.state == .on, "Record is off during the take")
        #expect(model.canStop, "the take goes on")
        await hal.feed(seconds: 0.2)
        await model.stop()
        await until("the finalize ends") { studio.transport == .idle }
        await model.close()
    }

    /// The head of a take that starts at frame 0 is before it during the pre-roll.
    @Test func aTimeBeforeTheStartShowsZero() {
        #expect(timeDisplayText(-120_000, rate: 48_000, playing: true) == "0:00:00.0")
        #expect(timeDisplayText(-1, rate: 48_000, playing: false) == "0:00:00.000")
        #expect(timeDisplayText(120_000, rate: 48_000, playing: true) == "0:00:02.5")
    }

    // MARK: A17 part

    /// Plan gate 1 item 2: an arm change while stopped shows the record-over warning after one
    /// loop turn. The display link is off, so no display tick writes it.
    @Test func anArmChangeWhileStoppedShowsRecordOver() async throws {
        let (model, studio, _) = try await open(tracks: TimelineViewTests.tracksThatDoNotFit, seconds: 20)
        await until("the window shows the lanes") { model.timelineView?.window != nil }
        let view = try #require(model.timelineView)
        view.viewWillMove(toWindow: nil)
        model.armed = []
        await studio.perform(.seek(.frame(100_000)))
        await until("the lanes publish the lanes in view") { model.timeline.visible != nil }
        let last = TrackID("t\(TimelineViewTests.tracksThatDoNotFit)")
        try #require(model.timeline.visible?.lanes.contains(TimelineViewTests.tracksThatDoNotFit - 1) == false)
        #expect(model.shown.recordOver.isEmpty)

        model.armed = [last]

        await until("the warning shows after the arm") { !model.shown.recordOver.isEmpty }
        #expect(model.shown.recordOver.reached.map(\.track) == [last])
        model.armed = ["t1"]
        await until("the warning goes for a lane in view") { model.shown.recordOver.isEmpty }
        await model.close()
    }
}
