import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import IOSurface
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The lanes as one layer of IOSurfaces written in place (decision 0022, timeline-layer criteria
/// 1, 4, 5, and 7). The fixture: tracks of 200 s of one file with a long name, split into clips of
/// 120 pt at 512 frames per point, with peaks. The lanes in view are 1440 x 376 pt.
@Suite(.serialized) @MainActor struct TimelineLayerTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    static let frames = 9_600_000
    static let peaks: [FileID: PeakState] = ["f1": .ready(randomPeaks(frames: frames))]

    /// The session of the fixture: `tracks` tracks, each with clips of 61,440 frames (120 pt). Track
    /// n splits 15 pt later than track n - 1, so no two lanes show the same pixels: a surface read
    /// at the rows of another lane shows other pixels.
    static func session(tracks: Int) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(
            AudioFile(
                id: "f1", path: "a-long-take-name-for-the-guest-interview.wav", layout: .mono, length: Frames(frames)))
        let ids = (1...tracks).map { TrackID("t\($0)") }
        for (n, track) in ids.enumerated() {
            try session.addTrack(track, name: "T\(n + 1)", layout: .mono)
            try session.place(
                Clip(id: ClipID("c\(n + 1)"), file: "f1", start: 0, offset: 0, length: Frames(frames)), on: track)
        }
        for (n, track) in ids.enumerated() {
            _ = try session.splitClips(
                at: stride(from: 61_440 + n * 7_680, to: frames, by: 61_440).map { Frames($0) }, on: [track])
        }
        return session
    }

    /// The lanes of the fixture in a window, at 512 frames per point, drawn once. The Studio gets
    /// the session and a save that does not write, as in `MouseEventBenchmark`.
    func lanes(tracks: Int = 6, onScreen: Bool = false) async throws -> (
        SessionWindow, Studio, NSWindow, TimelineScrollView
    ) {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 1, seconds: 1), app: app)
        let url = studio.url
        studio.environment.saveSession = { _, _ in url }
        let session = try Self.session(tracks: tracks)
        try studio.edit(ripple: false) { s throws(SessionError) in s = session }
        let (window, view) = standaloneLanes(model, studio, onScreen: onScreen)
        view.update(inputs(model, studio))
        drawNow(window)
        return (model, studio, window, view)
    }

    /// The inputs of SwiftUI: the Studio session and the Marks of the window, with the peaks.
    func inputs(_ model: SessionWindow, _ studio: Studio, laneHeight: Double = 100) -> LaneInputs {
        var inputs = laneInputs(model, studio, selection: model.timeline.selection)
        inputs.peaks = Self.peaks
        inputs.laneHeight = laneHeight
        inputs.scale = model.timeline.scale
        return inputs
    }

    /// Update `n` with new Marks on t2, and its draw.
    func update(
        _ n: inout Int, _ model: SessionWindow, _ studio: Studio, _ view: TimelineScrollView, _ window: NSWindow
    ) {
        n += 1
        model.timeline.marks = Marks(inPoint: Frames(n * 5_120), outPoint: Frames(n * 5_120 + 51_200), tracks: ["t2"])
        view.update(inputs(model, studio))
        drawNow(window)
    }
}
