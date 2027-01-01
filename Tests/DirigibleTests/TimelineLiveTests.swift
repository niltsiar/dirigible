import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The live take on the lanes (live take view, criteria C14 to C26, guards G1, G2, and G6 to
/// G8). The default state: tracks `t1` and `t2` with no clip, fit zoom (the closest zoom, 128
/// frames per point, for an empty session), origin 0,
/// and a take 1 at frame 0. The tests drive `tick` with a simulated head and add the spans through
/// the seam that `apply(.levels)` calls, so no clock and no device take part.
@Suite(.serialized) @MainActor struct TimelineLiveTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The host time of the take start.
    static let host: UInt64 = 1_000_000_000_000
    static let rate = 48_000.0

    @MainActor struct Lanes {
        let model: SessionWindow
        let studio: Studio
        let window: NSWindow
        let view: TimelineScrollView

        /// One display tick of the take with the head at `seconds`, then the draw.
        func tick(_ seconds: Double) {
            view.tick(playhead: seconds * TimelineLiveTests.rate, playback: .stopped, taking: true)
            drawNow(window)
        }

        /// A report of `track` for the host span from `from` to `to` seconds after the take start.
        func report(_ from: Double, _ to: Double, track: TrackID = "t1", peak: Float = 0.5, rms: Float = 0.25) {
            // Signed: a span can start before the take start.
            func host(_ seconds: Double) -> UInt64 { UInt64(Int64(TimelineLiveTests.host) + Int64(seconds * 1e9)) }
            let span = host(from)..<host(to)
            studio.addLive(
                track: track, level: ArmLevel(peak: peak, rms: rms, written: span), latencyNanos: 0,
                now: span.upperBound)
        }

        /// The stop: the head freezes at `seconds`, and the take finalizes.
        func stop(at seconds: Double) {
            studio.transport = .finalizing(take: 1)
            studio.live.stopHostNanos = host + UInt64(seconds * 1e9)
            studio.liveTracks = [:]
        }

        /// The SwiftUI update of the lanes, at the zoom of the window.
        func update(peaks: [FileID: PeakState]? = nil) {
            var inputs = laneInputs(model, studio, selection: model.timeline.selection)
            inputs.scale = model.timeline.scale
            if let peaks { inputs.peaks = peaks }
            view.update(inputs)
            drawNow(window)
        }

        /// The pixel column of a time at the zoom of the lanes.
        func column(_ seconds: Double) throws -> Int {
            let scale = try #require(view.lanes.surfaces.shown).scale
            return Int((seconds * TimelineLiveTests.rate / view.framesPerPoint * scale).rounded(.down))
        }

        /// The colors of the pixel column at `seconds` in `lane` on the front surface, from the
        /// top, as runs.
        func runs(at seconds: Double, lane: Int) throws -> [Run] {
            let window = try #require(view.lanes.surfaces.shown)
            let column = try column(seconds)
            var runs: [Run] = []
            for row in window.rows(of: lane..<lane + 1) {
                let pixel = try #require(view.lanes.surfaces.pixel(column: column, row: row))
                if runs.last?.color == pixel { runs[runs.count - 1].count += 1 } else { runs.append(Run(pixel, 1)) }
            }
            return runs
        }

        /// The palette of the live region: red while the take records (run 2026-10-11-ui-polish-header
        /// C19), the normal palette in the finalize.
        var palette: LanePalette {
            if case .recording = studio.transport { view.lanes.palette.live } else { view.lanes.palette }
        }

        /// The runs of a waveform column with `peak` and `rms` on the -60 dB scale, over the clip color,
        /// in a box wide enough for the bar. The finalize draws the bar and its edge row over them. The
        /// live palette has the clip color for the bar, and the live region has no edge.
        func waveform(peak: Float = 0.5, rms: Float = 0.25) throws -> [Run] {
            let window = try #require(view.lanes.surfaces.shown)
            func height(_ value: Float) -> Int {
                Int(((20 * log10(Double(value)) + 60) / 60 * Double(window.laneRows)).rounded())
            }
            let palette = self.palette
            let (p, r) = (height(peak), height(rms))
            var column =
                Array(repeating: palette.clip, count: window.laneRows - p)
                + Array(repeating: palette.peak, count: p - r)
                + Array(repeating: palette.rms, count: r)
            let barRows = Int((ClipLabel.barHeight * window.scale).rounded())
            for row in 0..<barRows - 1 where column[row] == palette.clip { column[row] = palette.bar }
            if case .recording = studio.transport {} else { column[barRows - 1] = palette.barEdge }
            return column.reduce(into: []) { runs, color in
                if runs.last?.color == color { runs[runs.count - 1].count += 1 } else { runs.append(Run(color, 1)) }
            }
        }

        func close() async {
            studio.transport = .idle
            _ = try? studio.edit(ripple: false) { s throws(SessionError) in try s.setRecording(nil) }
            window.close()
            await model.close()
        }
    }

    struct Run: Equatable, CustomStringConvertible {
        var color: UInt32
        var count: Int
        init(_ color: UInt32, _ count: Int) { (self.color, self.count) = (color, count) }
        var description: String { "\(String(color, radix: 16)) x\(count)" }
    }

    /// The same colors, each count within 1 pixel.
    static func near(_ runs: [Run], _ expected: [Run]) -> Bool {
        runs.count == expected.count
            && zip(runs, expected).allSatisfy { $0.color == $1.color && abs($0.count - $1.count) <= 1 }
    }

    /// The default state with `armed` armed, a take 1 that records from frame 0, and one tick at
    /// head 0. `build` adds clips to the session.
    func take(
        armed: [TrackID] = ["t1"], onScreen: Bool = false, _ build: (inout Session) throws -> Void = { _ in }
    ) async throws -> Lanes {
        try await Self.take(in: folder, app: app, armed: armed, onScreen: onScreen, build)
    }

    /// The fixture of `take` for other suites. With `ticks` false, the test gives the first tick,
    /// so its first tick with `taking` is a take start.
    static func take(
        in folder: TemporaryFolder, app: AppDelegate, armed: [TrackID] = ["t1"], onScreen: Bool = false,
        ticks: Bool = true, range: Recording.Range? = nil, _ build: (inout Session) throws -> Void = { _ in }
    ) async throws -> Lanes {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 1, seconds: 1), app: app)
        let url = studio.url
        studio.environment.saveSession = { _, _ in url }
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.addTrack("t2", name: "T2", layout: .mono)
        try build(&session)
        try session.setRecording(
            Recording(
                take: 1, playheadFrame: 0, takeStartHostTimeNanos: Self.host, armedTracks: armed, range: range))
        try studio.edit(ripple: false) { s throws(SessionError) in s = session }
        let (window, view) = standaloneLanes(model, studio, onScreen: onScreen)
        // Only the ticks of the test move the head.
        view.linkProxy?.view = nil
        let lanes = Lanes(model: model, studio: studio, window: window, view: view)
        lanes.update()
        studio.live.tracks = Dictionary(
            uniqueKeysWithValues: armed.map { ($0, LivePeaks(origin: 0, startHostNanos: Self.host, rate: 48_000)) })
        studio.live.arms = Dictionary(uniqueKeysWithValues: armed.enumerated().map { ($0 + 1, $1) })
        studio.live.epoch += 1
        studio.liveTracks = Dictionary(
            uniqueKeysWithValues: armed.map { ($0, LiveTrack(state: .recording, droppedFrames: 0, peak: 0)) })
        studio.transport = .recording(take: 1)
        if ticks { lanes.tick(0) }
        return lanes
    }

    // MARK: C17, C17b

    /// A track with no signal records as each other track.
    @Test(.tags(.goodTest), arguments: [LiveTrack.State.recording, .noSignal])
    func aLostDeviceLeavesAGap(_ state: LiveTrack.State) async throws {
        let lanes = try await take(armed: ["t1", "t2"])
        let (studio, palette) = (lanes.studio, lanes.palette)
        studio.liveTracks["t1"]?.state = state
        let rows = try #require(lanes.view.lanes.surfaces.shown).laneRows
        lanes.report(0, 1, track: "t1")
        lanes.report(0, 1, track: "t2")
        lanes.tick(1)
        studio.liveTracks["t2"]?.state = .deviceLost
        lanes.report(1, 2, track: "t1")
        lanes.tick(2.1)

        let waveform = try lanes.waveform()
        #expect(try lanes.runs(at: 1.5, lane: 1) == [Run(palette.lane, rows)], "the gap of the lost device")
        #expect(Self.near(try lanes.runs(at: 0.5, lane: 1), waveform))
        #expect(Self.near(try lanes.runs(at: 1.5, lane: 0), waveform))
        #expect(try lanes.runs(at: 2.05, lane: 0) == [Run(palette.clip, rows)], "the box goes to the head")

        lanes.stop(at: 2.5)
        lanes.tick(2.5)
        #expect(try lanes.runs(at: 2.05, lane: 0) == [Run(palette.lane, rows)], "the finalize: the covered frames only")
        #expect(Self.near(try lanes.runs(at: 1.5, lane: 0), try lanes.waveform()), "the finalize: the normal palette")
        await lanes.close()
    }

    // MARK: C19

    /// The label pixels: dark gray, not the blue of the RMS.
    func labelPixels(_ lanes: Lanes, from: Double, to: Double) throws -> [UInt32] {
        let window = try #require(lanes.view.lanes.surfaces.shown)
        let rows = window.rows(of: 0..<1)
        var pixels: [UInt32] = []
        for row in rows.lowerBound..<rows.lowerBound + Int(16 * window.scale) {
            for column in try lanes.column(from)..<lanes.column(to) {
                pixels.append(try #require(lanes.view.lanes.surfaces.pixel(column: column, row: row)))
            }
        }
        return pixels
    }

    @Test(.tags(.goodTest)) func theLiveRegionHasTheTakeLabel() async throws {
        let lanes = try await take()
        lanes.report(0, 1)
        lanes.tick(1)
        func gray(_ pixel: UInt32) -> Bool {
            let (r, g, b) = (Int(pixel >> 16 & 0xFF), Int(pixel >> 8 & 0xFF), Int(pixel & 0xFF))
            return r < 0x70 && abs(r - g) < 12 && abs(g - b) < 12
        }

        let recording = try labelPixels(lanes, from: 0, to: 1)
        #expect(recording.filter(gray).count > 10, "the label shows in the box")
        #expect(LiveLanes(lanes.studio, head: 48_000).take?.label == L10n.takeRecording.format(1))
        lanes.stop(at: 1)
        lanes.tick(1)
        #expect(LiveLanes(lanes.studio, head: 48_000).take?.label == L10n.takeFinishing.format(1))
        #expect(try labelPixels(lanes, from: 0, to: 1) != recording, "the finalize label shows")
        await lanes.close()
    }

    // MARK: C20

    @Test func liveColumnsAtTheClosestAndTheFitZoom() async throws {
        let lanes = try await take()
        let (model, view) = (lanes.model, lanes.view)
        // Bins of 50 ms with a loud bin at 0.6 s, after the take label.
        lanes.report(0, 0.6, peak: 0.1, rms: 0.05)
        lanes.report(0.6, 0.65, peak: 0.9, rms: 0.5)
        lanes.report(0.65, 0.9, peak: 0.1, rms: 0.05)
        model.timeline.scale = TimelineScale(framesPerPoint: 128)
        lanes.update()
        lanes.tick(0.9)
        let loud = try lanes.waveform(peak: 0.9, rms: 0.5)
        let quiet = try lanes.waveform(peak: 0.1, rms: 0.05)
        var columns: [String] = []
        for step in 1...9 {
            let seconds = 0.6 + Double(step) * 0.005
            let runs = try lanes.runs(at: seconds, lane: 0)
            if !Self.near(runs, loud) { columns.append("\(seconds): \(runs)") }
        }
        #expect(columns.isEmpty, "each column of the bin holds its value: \(columns), expected \(loud)")
        #expect(Self.near(try lanes.runs(at: 0.67, lane: 0), quiet))

        // Fit zoom of a 3 h history: one loud bin at 1 h.
        lanes.report(0.9, 10_800, peak: 0.1, rms: 0.05)
        lanes.report(3_600, 3_600.05, peak: 0.9, rms: 0.5)
        // The head at 98% of the view: Automatic Scroll would turn the page away from 1 h.
        model.timeline.follows = false
        model.timeline.scale = TimelineScale(framesPerPoint: 10_800 * Self.rate * 1.02 / Double(view.shown.width))
        lanes.update()
        lanes.tick(10_800)
        #expect(Self.near(try lanes.runs(at: 3_600.02, lane: 0), loud), "the column holds the largest bin")
        #expect(Self.near(try lanes.runs(at: 3_700, lane: 0), quiet))
        await lanes.close()
    }
}
