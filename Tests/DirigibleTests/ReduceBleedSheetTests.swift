import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The session of the Reduce Bleed tests, with the tracks in the order `tracks` gives. The device track
/// `mic` holds `c1` and `c2`. Each other track holds one clip, `c<n>` with n its index plus 2. A track
/// whose name starts with `call` is routed to an app.
func bleedSession(_ tracks: [String] = ["mic", "room", "call"]) throws -> Session {
    var session = Session(sampleRate: 48_000)
    try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: Frames(480_000)))
    for (index, track) in tracks.enumerated() {
        try session.addTrack(TrackID(track), name: track.capitalized, layout: .mono)
        let device = Route.device(uid: "d-\(track)", channels: .mono(1))
        try session.setRoute(track.hasPrefix("call") ? .app(bundleID: "us.zoom.xos") : device, track: TrackID(track))
        let ids = track == "mic" ? ["c1", "c2"] : ["c\(index + 2)"]
        for (number, id) in ids.enumerated() {
            try session.place(
                Clip(id: ClipID(id), file: "f1", start: Frames(number * 2_000), offset: 0, length: 1_000),
                on: TrackID(track))
        }
    }
    return session
}
