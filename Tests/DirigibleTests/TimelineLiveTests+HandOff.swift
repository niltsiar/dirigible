import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The store changes that are not an append, the hold of the head during the finalize, the
/// hand-off, the record over, the head line, and the surface guards of the live take (C16b,
/// C18, C21 to C26, G2, G6, G7).
extension TimelineLiveTests {

    // MARK: C18

    @Test func theLiveRegionCoversOldClipsAndTheirLabels() async throws {
        let lanes = try await take { session in
            try session.addFile(AudioFile(id: "old", path: "old-interview.wav", layout: .mono, length: 384_000))
            try session.place(Clip(id: "c1", file: "old", start: 0, offset: 0, length: 192_000), on: "t1")
            try session.place(Clip(id: "c2", file: "old", start: 216_000, offset: 216_000, length: 168_000), on: "t1")
        }
        let peaks: [FileID: PeakState] = ["old": .ready(randomPeaks(frames: 384_000))]
        lanes.update(peaks: peaks)
        lanes.report(0, 3)
        lanes.tick(3)

        let view = lanes.view
        let window = try #require(view.lanes.surfaces.shown)
        var inputs = try #require(view.lanes.inputs)
        inputs.session = try {
            var session = inputs.session
            try session.clear(0..<384_000, on: ["t1"])
            return session
        }()
        let bare = OwnedPixels.render(
            inputs, window, view.lanes.palette, live: LiveLanes(lanes.studio, head: view.lanes.liveHead))
        let (first, end) = (try lanes.column(0), try lanes.column(3))
        var differ = 0
        for row in window.rows(of: 0..<1) {
            let shown = try #require(view.lanes.surfaces.frontRow(row))
            for column in first..<end where shown[column - window.pixels.columns.lowerBound] != bare.pixel(column, row)
            {
                differ += 1
            }
        }
        #expect(differ == 0, "the live region covers the old clip and its label: \(differ) pixels")
        #expect(try TimelineLayerTests.wrongPixels(view).count == 0)
        let box = try #require(view.lanes.clipFrame("c2"))
        #expect(try darkPixels(view.lanes, in: box) > 10, "the label of the clip after the head")
        await lanes.close()
    }

    // MARK: C22, C23

    /// The pixels of lane 0 from 110 pt (after the label) to the column before the end of `seconds`.
    /// The rows under the top 8 pt: there the clip after the finalize has its gain line and fade
    /// handles (run 11b-1), and the live take has none.
    func takePixels(_ lanes: Lanes, seconds: Double) throws -> [[UInt32]] {
        let window = try #require(lanes.view.lanes.surfaces.shown)
        // Each label chip of lane 0 ends before 110 pt: a chip starts 10 pt after its box at 0 pt,
        // and it is 6 pt wider than its text.
        let session = laneInputs(lanes.model, lanes.studio, selection: lanes.model.timeline.selection).session
        let clips = session.tracks[0].clips.map {
            TimelineDocumentView.labelText(session.name(of: $0), gain: $0.gain, locale: .current)
        }
        let texts = clips + [L10n.takeRecording.format(1), L10n.takeFinishing.format(1)]
        let chipEnd = texts.map { 16 + ClipLabel.width(of: $0) }.max() ?? 0
        #expect(chipEnd < 110, "a label chip ends at \(chipEnd) pt: \(texts)")
        let first = Int(110 * window.scale) - window.pixels.columns.lowerBound
        let end = try lanes.column(seconds) - 1 - window.pixels.columns.lowerBound
        return try window.rows(of: 0..<1).dropFirst(Int(LaneGeometry.handleSize * window.scale)).map {
            Array(try #require(lanes.view.lanes.surfaces.frontRow($0))[first..<end])
        }
    }

    /// A take of 2 s with four levels, stopped and drawn. Returns the live pixels of the take.
    func stoppedTake() async throws -> (Lanes, [[UInt32]]) {
        let lanes = try await take()
        lanes.report(0, 0.5)
        lanes.report(0.5, 1, peak: 0.9, rms: 0.4)
        lanes.report(1, 1.5, peak: 0.2, rms: 0.1)
        lanes.report(1.5, 2, peak: 0.6, rms: 0.3)
        lanes.tick(2)
        lanes.stop(at: 2)
        lanes.tick(2)
        return (lanes, try takePixels(lanes, seconds: 2))
    }

    @Test(.tags(.goodTest), arguments: [nil, PeakState.computing])
    func theFirstDrawAfterTheFinalizeShowsTheLiveWaveform(_ state: PeakState?) async throws {
        let (lanes, live) = try await stoppedTake()
        let view = lanes.view
        try lanes.handOff(seconds: 2)
        let draws = view.lanes.draws
        view.tick(playhead: 2 * Self.rate, playback: .stopped)
        drawNow(lanes.window)
        #expect(view.lanes.draws == draws, "the hand-off waits for the session of SwiftUI")

        lanes.update(peaks: state.map { ["take-t1": $0] } ?? [:])
        #expect(try takePixels(lanes, seconds: 2) == live, "the first draw after the finalize")
        view.tick(playhead: 2 * Self.rate, playback: .stopped)
        drawNow(lanes.window)
        #expect(view.lanes.drawnRect.width >= view.shown.width, "G2: the epoch draws the lanes in view")
        #expect(try takePixels(lanes, seconds: 2) == live, "the clip draws the live peaks of its file")
        await lanes.close()
    }

    /// A draw that does not come from a tick (a new backing scale, a scroll, a refused retry)
    /// also waits for the session of SwiftUI at the hand-off, so it shows no old clips.
    @Test(.tags(.goodTest)) func aDrawWithNoTickWaitsForTheSessionAtTheHandOff() async throws {
        let (lanes, live) = try await stoppedTake()
        let view = lanes.view
        try lanes.handOff(seconds: 2)
        let draws = view.lanes.draws
        view.lanes.needsDisplay = true
        drawNow(lanes.window)
        #expect(view.lanes.draws == draws, "a draw with no tick did not wait for the session of SwiftUI")

        lanes.update(peaks: ["take-t1": .computing])
        drawNow(lanes.window)
        #expect(view.lanes.draws > draws, "the session of SwiftUI did not draw")
        #expect(try takePixels(lanes, seconds: 2) == live, "the draw after the session shows the live peaks")
        await lanes.close()
    }

    // MARK: C24

    @Test(.tags(.goodTest)) func aFinalizeErrorRemovesTheLiveRegion() async throws {
        let lanes = try await take()
        let (view, studio) = (lanes.view, lanes.studio)
        lanes.report(0, 1)
        lanes.tick(1)
        lanes.stop(at: 1)
        lanes.tick(1)
        #expect(Self.near(try lanes.runs(at: 0.5, lane: 0), try lanes.waveform()), "the live region shows")

        studio.dropLiveTake()
        studio.transport = .idle
        view.displayTick()
        drawNow(lanes.window)

        let rows = try #require(view.lanes.surfaces.shown).laneRows
        #expect(try lanes.runs(at: 0.5, lane: 0) == [Run(view.lanes.palette.lane, rows)])
        #expect(Double(view.lanes.playhead.position.x) == Double(studio.playhead.count) / view.framesPerPoint)
        await lanes.close()
    }
}

@MainActor extension TimelineLiveTests.Lanes {
    /// The hand-off of a finalize that succeeds: a take clip of the file `take-<track>` of
    /// `seconds` on each armed track, from frame 0. Then the transport is idle. SwiftUI does not
    /// have the new session yet.
    func handOff(seconds: Double) throws {
        var finalized = studio.session
        let armed = finalized.recording?.armedTracks ?? []
        try finalized.setRecording(nil)
        let length = Frames(Int(seconds * TimelineLiveTests.rate))
        for track in armed {
            let file = FileID("take-\(track.rawValue)")
            try finalized.addFile(AudioFile(id: file, path: "\(file.rawValue).wav", layout: .mono, length: length))
            try finalized.place(
                Clip(id: ClipID(file.rawValue), file: file, start: 0, offset: 0, length: length), on: track)
        }
        studio.handOffLive(finalized)
        studio.transport = .idle
        try studio.edit(ripple: false) { s throws(SessionError) in s = finalized }
    }
}
