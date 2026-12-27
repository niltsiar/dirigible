import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Track > Monitor Track (decision 0044, run 1a): the window state, the menu item rules, and the
/// quiet text, with real windows, real packages, and the counting HAL.
@MainActor struct TrackMonitorMenuTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws { folder = try TemporaryFolder() }

    /// `t1` on channel 1 of `duo`, `t2` on channel 2, `t3` on an app, and `t4` with no route.
    func package() async throws -> URL {
        let package = folder.url.appending(path: "listen.dirigible")
        try await Task.detached {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.addTrack("t3", name: "Call", layout: .mono)
            try session.addTrack("t4", name: "Spare", layout: .mono)
            try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
            try session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
            try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t3")
            try session.write(to: package)
        }.value
        return package
    }

    /// A window on `package` with the counting HAL.
    func window(_ package: URL) async throws -> (SessionWindow, Studio) {
        let window = await app.open(package)
        let studio = try #require(await window.opened() ? window.studio : nil)
        studio.environment = hal.environment
        return (window, studio)
    }

    /// A click on the header of `track`: it is the only selected track.
    func select(_ track: TrackID, in window: SessionWindow, _ studio: Studio) {
        window.timeline.selection = Selection.none.clickingHeader(
            track, command: false, shift: false, in: studio.session)
    }

    // MARK: A14 and A15

    @Test func aClickMonitorsATrackThatIsNotArmed() async throws {
        let (window, studio) = try await window(try await package())
        window.armed = []
        select("t2", in: window, studio)
        window.toggleListen()
        await until("A15: a track that is not armed plays and meters") {
            studio.listeners["duo"] != nil && studio.liveTracks["t2"]?.state == .monitoring
        }
        await window.close()
    }

    // MARK: A20

    @Test func noAccessTurnsTheMonitorOff() async throws {
        let (window, studio) = try await window(try await package())
        studio.environment.microphoneAccess = { .denied }
        select("t1", in: window, studio)
        window.toggleListen()
        await until("A20: the access alert shows") { window.alert == .microphone(.denied) }
        #expect(window.listened.isEmpty && !window.listensSelection, "A20: the item turns off")
        #expect(studio.listeners.isEmpty && hal.isFree, "A20: no device is held")
        await window.close()
    }

    /// A round that waits for the access prompt reads the listened tracks again after the grant.
    /// So a round with no listened track, while the prompt shows, wins (code gate round 2, item 1).
    /// The window rounds come from the observation of `listened`. The meter request is the last
    /// write of a round, so a marker in it shows when the listen step of a round ended.
    @Test func aGrantReadsTheListenedTracksAgain() async throws {
        let (window, studio) = try await window(try await package())
        let granted = OSAllocatedUnfairLock(initialState: false)
        studio.environment.microphoneAccess = { granted.withLock { $0 } ? nil : .notDetermined }
        var asks = 0
        var answered = false
        window.requestMicrophoneAccess = {
            asks += 1
            while !answered { try? await Task.sleep(for: .milliseconds(5)) }
            return true
        }
        window.listened = ["t1"]
        await until("the round shows the prompt") { asks == 1 }

        granted.withLock { $0 = true }
        studio.monitorRequest = ["marker"]
        window.listened = []
        await until("the round with no track ends") { studio.monitorRequest.isEmpty }
        studio.monitorRequest = ["marker"]
        answered = true
        await until("the round after the grant ends") { studio.monitorRequest.isEmpty }

        #expect(asks == 1, "one round showed the prompt")
        #expect(studio.listeners.isEmpty, "the round after the grant listens to no track")
        await window.close()
    }
}
