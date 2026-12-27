import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A Finder drop of audio files on a session with no tracks (run empty-drop-lane-click, D1 to D9).
/// A fake `NSDraggingInfo` gives the drag; the Finder drag itself is manual check M1.
@Suite(.serialized) @MainActor struct EmptyDropTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        folder = try TemporaryFolder()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// A WAV of 1 s of silence in the test folder.
    func wav(_ name: String, channels: Int = 1, rate: Int = 48_000) throws -> URL {
        let url = folder.url.appending(path: name)
        try writePCM16WAV(url, channels: channels, rate: rate, frames: rate)
        return url
    }

    /// An open session at 48 kHz with no tracks, and its window.
    func openEmpty() async throws -> (SessionWindow, Studio, NSWindow) {
        let url = folder.url.appending(path: "empty.dirigible")
        try await Task.detached { try Session.create(at: url, sampleRate: 48_000) }.value
        let model = await app.open(url)
        let studio = try #require(await model.opened() ? model.studio : nil)
        return (model, studio, try #require(model.window))
    }

    /// The view of the empty window that takes a file drag: the one that registers for file URLs.
    func host(in window: NSWindow) async throws -> NSView {
        var found: NSView?
        await until("the empty window has a view that takes a file drag") {
            window.contentView?.layoutSubtreeIfNeeded()
            found = dragTargets(under: window.contentView).first
            return found != nil
        }
        return try #require(found)
    }

    private func dragTargets(under view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return (view.registeredDraggedTypes.contains(.fileURL) ? [view] : [])
            + view.subviews.flatMap { dragTargets(under: $0) }
    }

    /// D1: one mono file makes one mono track at frame 0, and the lanes show.
    @Test func aDropOnAnEmptySessionMakesATrack() async throws {
        let (model, studio, window) = try await openEmpty()
        let host = try await host(in: window)

        #expect(await drop(fileDrag([try wav("Host.wav")]), on: host, model))

        let track = try #require(studio.session.tracks.first)
        #expect(studio.session.tracks.count == 1 && track.name == "Host" && track.layout == .mono, "one mono track")
        let placed = studio.session.clip("Host")
        #expect(placed?.track == track.id && placed?.clip.start == 0 && placed?.clip.length == 48_000, "the clip")
        #expect(model.timeline.selection == ClipSet(["Host"]).map { .clips($0) }, "the new clip is selected")
        await until("the window shows the lanes") { model.timelineView?.window != nil }
        await model.close()
    }

    /// D2: three files make three tracks in the drag order, each clip at frame 0. One Undo removes
    /// the last track; three Undos show the empty state again.
    @Test func aDropOfThreeFilesMakesOneTrackEachInDragOrder() async throws {
        let (model, studio, window) = try await openEmpty()
        let host = try await host(in: window)

        #expect(await drop(fileDrag([try wav("b.wav"), try wav("a.wav"), try wav("c.wav")]), on: host, model))

        #expect(studio.session.tracks.map(\.name) == ["b", "a", "c"], "the drag order")
        #expect(["b", "a", "c"].allSatisfy { studio.session.clip(ClipID($0))?.clip.start == 0 }, "each clip at 0")
        #expect(model.timeline.selection == ClipSet(["a", "b", "c"]).map { .clips($0) }, "the three clips")
        model.undo()
        #expect(studio.session.tracks.map(\.name) == ["b", "a"], "one Undo removes the track of c")
        model.undo()
        model.undo()
        #expect(studio.session.tracks.isEmpty, "three Undos")
        _ = try await self.host(in: window)
        await model.close()
    }

    /// D3: a mono file and a stereo file make a mono track and a stereo track.
    @Test func eachNewTrackTakesTheLayoutOfItsFile() async throws {
        let (model, studio, window) = try await openEmpty()
        let host = try await host(in: window)

        #expect(await drop(fileDrag([try wav("m.wav"), try wav("s.wav", channels: 2)]), on: host, model))

        #expect(studio.session.tracks.map(\.layout) == [.mono, .stereo])
        await model.close()
    }

    /// D4: a file at 44.1 kHz converts to the session rate of 48 kHz.
    @Test func aFileAtAnotherRateConvertsToTheSessionRate() async throws {
        let (model, studio, window) = try await openEmpty()
        let host = try await host(in: window)

        #expect(await drop(fileDrag([try wav("low.wav", rate: 44_100), try wav("high.wav")]), on: host, model))

        for name in ["low", "high"] {
            let length = try #require(studio.session.clip(ClipID(name))?.clip.length.count)
            #expect(abs(length - 48_000) <= 1, "\(name) has \(length) frames")
        }
        #expect(studio.session.sampleRate == 48_000)
        await model.close()
    }
}
