import DirigibleCore
import Foundation
import Testing

/// `dirigible track follow`, `info`, and the ripple commands with a follow track (decision 0073,
/// criteria C36, C37, C51, C55). Fixture F: track `host` with h 0 ..< 960 000, track `bed` with
/// bed 0 ..< 960 000, and track `sfx` with w at 192 000, x at 264 000 (12 000), and y at 360 000.
/// The cut is 240 000 ..< 336 000. `follow` names the tracks that follow.
struct FollowTrackCommandLineTests {
    static func package(w: Int = 24_000, follow: [TrackID] = ["bed", "sfx"]) throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for (track, file) in [("host", "h"), ("bed", "b"), ("sfx", "s")] {
            try session.addTrack(TrackID(track), name: track, layout: .mono)
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: 1_000_000))
        }
        try session.place(Clip(id: "h", file: "h", start: 0, offset: 0, length: 960_000), on: "host")
        try session.place(Clip(id: "bed", file: "b", start: 0, offset: 0, length: 960_000), on: "bed")
        for clip in [
            Clip(id: "w", file: "s", start: 192_000, offset: 0, length: Frames(w)),
            Clip(id: "x", file: "s", start: 264_000, offset: 100_000, length: 12_000),
            Clip(id: "y", file: "s", start: 360_000, offset: 200_000, length: 48_000),
        ] { try session.place(clip, on: "sfx") }
        if !follow.isEmpty { try session.setFollowTrack(true, tracks: follow) }
        return try TemporaryPackage(session)
    }

    static let cut = ["clip", "ripple-delete", "PKG", "--from", "240000", "--to", "336000"]

    private func follows(_ package: TemporaryPackage) throws -> [String] {
        try package.read().tracks.filter(\.isFollowTrack).map(\.id.rawValue)
    }
}
