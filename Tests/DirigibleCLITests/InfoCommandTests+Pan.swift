import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the pan of each track (decision 0085 D8, C8).
extension InfoCommandTests {
    /// Track `t1` is at -30, `t2` at 100, and `t3` at the center.
    static func panned() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setPan(try TrackPan(-30), track: "t1")
        try session.setPan(try TrackPan(100), track: "t2")
        return try TemporaryPackage(session)
    }
}
