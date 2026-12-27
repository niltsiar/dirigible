import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the de-ess of each track whose de-ess is not off
/// (decision 0086, C10 a).
extension InfoCommandTests {
    /// Track `t1` has 10 dB at 6,000 Hz, `t2` a bypassed 40 dB at 2,000 Hz, and `t3` the de-ess off.
    static func deessed() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setDeEss([
            "t1": try TrackDeEssCommandTests.deess(6_000, 10),
            "t2": try TrackDeEssCommandTests.deess(2_000, 40, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }
}
