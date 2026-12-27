import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Observation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The lane pixels change only when a drawn input changes, and the follow turns pages (decision
/// 0017, timeline-view criteria 10, 14, and 24). The lanes are 1440 pt wide at 512 frames per
/// point: 737,280 frames in view.
@Suite(.serialized) @MainActor struct TimelineFollowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func lanes(seconds: Int = 60) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: seconds), app: app)
        let (window, view) = standaloneLanes(model, studio)
        return (model, studio, window, view)
    }

    static let forward = Playback.playing(Shuttle(direction: .forward, rate: .one))
    static let reverse = Playback.playing(Shuttle(direction: .reverse, rate: .one))

    /// Criterion 14: a user scroll during play holds the follow, and the play goes on.
    @Test func aUserScrollDuringPlayHoldsTheFollowAndThePlayGoesOn() async throws {
        let (model, studio, lanesWindow, view) = try await lanes()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        view.tick(playhead: 0, playback: studio.playback)

        liveScroll(view, toFrame: 500_000)
        let origin = view.origin
        view.tick(playhead: origin + view.visibleFrames + 10_000, playback: studio.playback)

        #expect(model.timeline.followHeld)
        #expect(view.origin == origin, "no page turn during the hold")
        #expect(studio.playback == Self.forward, "the play goes on")
        await studio.perform(.playStop)
        lanesWindow.close()
        await model.close()
    }

    /// Criterion 24: a play of 100 ms (about 3 polls) runs no `updateNSView` in a real window. SwiftUI
    /// also skips `updateNSView` for equal inputs, so the test also tracks the reads of the lane
    /// inputs: no poll changes them. With the macOS setting "prefer tabs: always", a window of a
    /// parallel test joins the tab group of this window and resizes it; the new width writes
    /// `timeline.visible`. So the window of this test opens with no automatic tabbing.
    @Test func aPlayRunsNoUpdateNSView() async throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        let window = await app.open(try await timelinePackage(in: folder.url, tracks: 2, seconds: 2, audio: true))
        let studio = try #require(await window.opened() ? window.studio : nil)
        await until("the window shows the lanes") { (window.timelineView?.updates ?? 0) > 0 }
        let view = try #require(window.timelineView)
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        let updates = view.updates
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = laneInputs(window, studio, laneHeight: 100)
        } onChange: {
            changed.withLock { $0 = true }
        }

        try await Task.sleep(for: .milliseconds(100))

        #expect(view.updates == updates)
        #expect(!changed.withLock { $0 }, "a poll changed a lane input")
        #expect(studio.playback == Self.forward, "the play goes on")
        await studio.perform(.playStop)
        await window.close()
    }
}
