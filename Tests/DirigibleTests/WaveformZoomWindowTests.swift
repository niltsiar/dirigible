import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The waveform zoom of a session window: Waveform Zoom In and Out step the ranges, the range
/// is window state, and Reset goes to the app default. 2 tracks of 20 s with a file on disk.
@Suite(.serialized) @MainActor struct WaveformZoomWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let lanes = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20, audio: true))
        lanes.3.viewWillMove(toWindow: nil)
        return lanes
    }

    /// Waits until the lanes of `view` have the inputs of `range`.
    func shows(_ range: WaveformRange, _ view: TimelineScrollView, _ window: NSWindow) async -> Bool {
        await until("the lanes draw at \(range.rawValue) dB") {
            window.contentView?.layoutSubtreeIfNeeded()
            return view.lanes.inputs?.range == range
        }
        return view.lanes.inputs?.range == range
    }

    /// A new window opens at the app default, and a step in one window leaves the other window alone.
    @Test func eachWindowHasItsRange() async throws {
        let (first, _, firstWindow, firstView) = try await open()
        let other = folder.url.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let (second, _, _, secondView) = try await openLanes(
            app, try await timelinePackage(in: other, tracks: 2, seconds: 20, audio: true))
        secondView.viewWillMove(toWindow: nil)

        first.run(.waveformZoomIn)
        #expect(await shows(.db72, firstView, firstWindow))
        #expect(second.timeline.waveformRange == .db60 && secondView.lanes.inputs?.range == .db60, "the second window")

        app.waveformRangeDefault = .db96
        let third = folder.url.appending(path: "third", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
        let (new, _, newWindow, newView) = try await openLanes(
            app, try await timelinePackage(in: third, tracks: 2, seconds: 20, audio: true))
        newView.viewWillMove(toWindow: nil)
        #expect(await shows(.db96, newView, newWindow), "a new window opens at the default")
        #expect(first.timeline.waveformRange == .db72 && second.timeline.waveformRange == .db60, "open windows keep R")
        for model in [first, second, new] { await model.close() }
    }

    /// The default is in the app preferences as the dB. A value that is not a range reads as 60 dB.
    @Test func theDefaultIsStoredAndRead() {
        let preferences = TemporaryDefaults()
        let defaults = preferences.defaults
        let stored = AppDelegate(recordings: nil, defaults: defaults)
        #expect(stored.waveformRangeDefault == .db60, "nothing stored: 60 dB")
        stored.waveformRangeDefault = .db96
        #expect(defaults.integer(forKey: AppDelegate.waveformRangeKey) == 96)
        #expect(AppDelegate(recordings: nil, defaults: defaults).waveformRangeDefault == .db96)
        defaults.set(50, forKey: AppDelegate.waveformRangeKey)
        #expect(AppDelegate(recordings: nil, defaults: defaults).waveformRangeDefault == .db60, "50 is no range")
    }
}
