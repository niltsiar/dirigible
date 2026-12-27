import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// The follow alert and the window rules of Follow in Ripples (decision 0073, criteria C36, C39).
/// Fixture F: track `host` (h 0 ..< 960 000), track `bed` (follows, bed 0 ..< 960 000), and track
/// `sfx` (follows) with w at 192 000 (48 001 frames), x at 264 000 (12 000), and y at 360 000.
@Suite(.serialized) @MainActor struct FollowTrackAlertTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    static let cut: Range<Frames> = 240_000..<336_000

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// `wLength` 48 001 makes a ripple of `cut` refuse (x would cover w); 24 000 lets it pass (C32).
    func package(
        wLength: Frames = 48_001, follow: [TrackID] = ["bed", "sfx"], name: String = "f", pendingTake: Bool = false
    ) async throws -> URL {
        let url = folder.url.appending(path: "\(name).dirigible")
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            var session = Session(sampleRate: 48_000)
            for (track, name, file) in [("host", "Host", "h"), ("bed", "Bed", "b"), ("sfx", "Sfx", "s")] {
                try session.addTrack(TrackID(track), name: name, layout: .mono)
                try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: 1_000_000))
            }
            try session.place(Clip(id: "h", file: "h", start: 0, offset: 0, length: 960_000), on: "host")
            try session.place(Clip(id: "bed", file: "b", start: 0, offset: 0, length: 960_000), on: "bed")
            for clip in [
                Clip(id: "w", file: "s", start: 192_000, offset: 0, length: wLength),
                Clip(id: "x", file: "s", start: 264_000, offset: 100_000, length: 12_000),
                Clip(id: "y", file: "s", start: 360_000, offset: 200_000, length: 48_000),
            ] { try session.place(clip, on: "sfx") }
            try session.setFollowTrack(true, tracks: follow)
            if pendingTake {
                try session.setRecording(
                    Recording(
                        take: 1, playheadFrame: 0, takeStartHostTimeNanos: 1_000_000_000_000, armedTracks: ["host"]))
            }
            try session.write(to: url)
        }.value
        return url
    }
}
